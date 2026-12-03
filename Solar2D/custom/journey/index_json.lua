-- custom/journey/index_json.lua — `index.json`: one file, two concerns (design §4.3).
--
--   catalog   a cache      — disposable, replaced wholesale by each sync (R-3)
--   downloads the record   — losing it is recovered by the reconcile scan (R-5)
--
-- Everything here is deliberately paranoid, because this file is the only thing that knows what
-- the user paid for and what is on disk: a bad byte must cost a scan, never a library.

local json = require("json")
local paths = require("custom.journey.paths")

local M = {}

M.SCHEMA = 1
M.FILE = "index.json"
M.BAD = "index.json.bad"

local function now()
  return paths.stamp()
end

function M.empty(options)
  options = options or {}
  return {
    schemaVersion = M.SCHEMA,
    app = {
      book = options.book or "journey",
      bundle = options.bundle or "com.kwiksher.kwik5.journey",
    },
    entitlement = {
      product = options.product or "journey_archive",
      provider = "none",
      active = false,
      state = "UNKNOWN",
      activationId = nil,
      updatedAt = now(),
    },
    catalog = { etag = nil, fetchedAt = nil, latest = nil, baseUrl = nil, langs = {},
                sets = {} },
    downloads = {},
    thumbs = {},
    ui = { lastOpened = nil, lastKind = "html", lang = nil,
           sets = { selected = nil, shown = {}, order = {} } },
  }
end

-- ------------------------------------------------------------------ shape

-- A file written by an older/newer build must still be readable: fill what is missing, never
-- invent entitlement, never drop a download (`R-7`).
local function normalize(index)
  index.schemaVersion = index.schemaVersion or M.SCHEMA
  index.app = index.app or {}
  index.entitlement = index.entitlement or {}
  index.catalog = index.catalog or {}
  index.downloads = index.downloads or {}
  index.thumbs = index.thumbs or {}
  index.ui = index.ui or {}
  -- schema v2 nests journeys in sets; a v1 catalog keeps its flat list and `catalog.rawSets()`
  -- presents it as one anonymous set (§4.3 migration). Both shapes are tolerated here.
  if type(index.catalog.sets) ~= "table" then index.catalog.sets = {} end
  if index.catalog.journeys ~= nil and type(index.catalog.journeys) ~= "table" then
    index.catalog.journeys = {}
  end
  -- per-device set state (issue #5): never published, always present
  local sets = index.ui.sets
  if type(sets) ~= "table" then sets = {} index.ui.sets = sets end
  if type(sets.shown) ~= "table" then sets.shown = {} end
  if type(sets.order) ~= "table" then sets.order = {} end
  -- §4.3 calls the rest state "partial"; the ledger (design §10.8) calls it "available". One name
  -- in memory, so `fsm.next` never sees a state it does not know.
  for _, record in pairs(index.downloads) do
    if record.status == "partial" then record.status = "available" end
  end
  if index.entitlement.active == nil then index.entitlement.active = false end
  if index.ui.lastKind == nil then index.ui.lastKind = "html" end
  return index
end

-- ------------------------------------------------------------------ load

--- @return index, status  status ∈ fresh | ok | rebuilt | unsupported
function M.load(options)
  options = options or {}
  local body, readErr = paths.read(M.FILE)
  if not body then
    return normalize(M.empty(options)), "fresh", readErr
  end
  local ok, decoded = pcall(json.decode, body)
  if not ok or type(decoded) ~= "table" then
    M.quarantine()
    return normalize(M.empty(options)), "rebuilt", "index.json was not JSON"
  end
  if decoded.schemaVersion ~= nil and decoded.schemaVersion ~= M.SCHEMA then
    -- unknown schema: read-only mode, refuse to download (R-7) — but list what is there
    return normalize(decoded), "unsupported", "schema " .. tostring(decoded.schemaVersion)
  end
  return normalize(decoded), "ok"
end

function M.quarantine()
  local body = paths.read(M.FILE)
  if not body then return false end
  paths.remove(M.BAD)                     -- one slot; the previous corrupt file is not a museum
  local ok, err = paths.rename(M.FILE, M.BAD)
  return ok, err
end

-- ------------------------------------------------------------------ save

-- Write a sibling temp then rename: a kill leaves either the old file or the new one, never a
-- half-written index (`R-10` for the record rather than the media).
function M.save(index)
  local ok, encoded = pcall(json.encode, normalize(index))
  if not ok then return nil, "encode failed: " .. tostring(encoded) end
  local tmp = paths.partial(M.FILE)
  local written, writeErr = paths.write(tmp, encoded)
  if not written then return nil, writeErr end
  local renamed, renameErr = paths.rename(tmp, M.FILE)
  if not renamed then return nil, renameErr end
  return true
end

-- ------------------------------------------------------------------ reconcile

--- Adopt folders that exist, demote records whose files are gone. Returns index, changes[].
function M.reconcile(index)
  local changes = {}
  local seen = {}

  for _, id in ipairs(paths.list(paths.JOURNEYS_DIR())) do
    local dir = paths.journeyDir(id)
    if paths.isDir(dir) then
      seen[id] = true
      local record = index.downloads[id]
      local meta = nil
      local body = paths.read(paths.join(dir, "meta.json"))
      if body then
        local ok, decoded = pcall(json.decode, body)
        meta = ok and type(decoded) == "table" and decoded or nil
      end
      if meta and meta.files and meta.files.html then
        -- `complete` means EVERY declared role is on disk at the declared size (R-14). Checking
        -- only the html promoted a half-downloaded journey to complete (measured: an interrupted
        -- mp4 left `complete` with files = {html, meta}).
        local present, missingRole = {}, nil
        for role, ref in pairs(meta.files or {}) do
          if role ~= "thumb" then
            local relative = paths.join(dir, paths.fileName(role) or role)
            local size = paths.size(relative)
            local expected = tonumber(ref.bytes)
            if size and expected and size == expected then
              present[role] = { name = paths.fileName(role), bytes = size, sha256 = ref.sha256,
                                verified = false }
            else
              missingRole = missingRole or role
            end
          end
        end
        local complete = (missingRole == nil) and present.html ~= nil
        if not record then
          index.downloads[id] = {
            id = id,
            date = meta.date or id,
            title = meta.title or id,
            status = complete and "complete" or "available",
            source = "recovered",
            files = present,
            downloadedAt = nil,
            lastError = (not complete) and ("recovered without " .. tostring(missingRole)) or nil,
          }
          changes[#changes + 1] = "adopted " .. id .. " (" .. index.downloads[id].status .. ")"
        elseif record.status ~= "complete" and complete then
          record.status = "complete"
          record.files = present
          record.lastError = nil
          changes[#changes + 1] = "promoted " .. id .. " to complete"
        elseif record.status == "complete" and not complete then
          record.status = "available"
          record.lastError = "recovered without " .. tostring(missingRole)
          changes[#changes + 1] = "demoted " .. id .. " (missing " .. tostring(missingRole) .. ")"
        end
      elseif not record then
        changes[#changes + 1] = "ignored " .. id .. " (no readable meta.json)"
      end
    end
  end

  for id, record in pairs(index.downloads) do
    if not seen[id] and (record.status == "complete" or record.status == "available") then
      record.status = "available"
      record.lastError = "files are gone"
      changes[#changes + 1] = "demoted " .. id .. " (files are gone)"
    end
  end

  return index, changes
end

-- ------------------------------------------------------------------ entitlement + downloads

function M.setEntitlement(index, entitlement)
  local current = index.entitlement or {}
  local active = entitlement.active == true
  local state = entitlement.state or (active and "GRANTED" or "NOT_GRANTED")
  local changed = (current.active == true) ~= active or current.state ~= state
  index.entitlement = {
    product = entitlement.product or current.product or "journey_archive",
    provider = entitlement.provider or current.provider or "none",
    active = active,
    state = state,
    activationId = entitlement.activationId or nil,
    updatedAt = now(),
  }
  return index, changed
end

function M.upsertDownload(index, record)
  index.downloads[record.id] = record
  return record
end

function M.download(index, id)
  return index.downloads[id]
end

--- Re-key downloads made before sets and languages were namespaced (schema v2, issues #5/#6).
---
--- A v1 install holds `index.downloads["2026-11-28"]` and `journeys/2026-11-28/`. The catalog now
--- addresses the same journey as `cloud__en__2026-11-28`, so without this every existing download
--- would look absent and its bytes would be orphaned. Run it after a sync, when the real sets and
--- languages are known: the folder's own `meta.json` supplies the language, and a date claimed by
--- more than one entry (two translations) is left alone rather than guessed.
--- @return list of "old -> new" strings for the log
function M.migrateKeys(index, catalog)
  local moves = {}
  local pending = {}
  for key, record in pairs(index.downloads or {}) do
    local entry = catalog.find(index, key)
    -- a bare date still resolves through the ambiguity rule, but it is not the canonical key
    if not entry or entry.key ~= key then
      pending[#pending + 1] = { key = key, record = record }
    end
  end
  for _, item in ipairs(pending) do
    local key, record = item.key, item.record
    local date, language = record.date or key, nil
    local body = paths.read(paths.join(paths.journeyDir(key), "meta.json"))
    if body then
      local ok, meta = pcall(json.decode, body)
      if ok and type(meta) == "table" then
        date = meta.date or date
        language = meta.language
      end
    end
    local match = nil
    for _, entry in ipairs(catalog.journeys(index)) do
      if (entry.id == key or entry.date == date) and (language == nil or entry.language == language) then
        if match then match = false break end   -- ambiguous: never guess a translation
        match = entry
      end
    end
    if match and match.key ~= key then
      local ok = paths.rename(paths.journeyDir(key), paths.journeyDir(match.key))
      if ok then
        if paths.exists(paths.thumbnail(key)) then
          paths.rename(paths.thumbnail(key), paths.thumbnail(match.key))
        end
        if index.thumbs and index.thumbs[key] then
          index.thumbs[match.key] = index.thumbs[key]
          index.thumbs[key] = nil
        end
        record.id = match.key
        record.entry = nil
        index.downloads[match.key] = record
        index.downloads[key] = nil
        moves[#moves + 1] = key .. " -> " .. match.key
      end
    end
  end
  return moves
end

function M.setThumb(index, id, thumb)
  if thumb then index.thumbs[id] = thumb else index.thumbs[id] = nil end
end

return M
