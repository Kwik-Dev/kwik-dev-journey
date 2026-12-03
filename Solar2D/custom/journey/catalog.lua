-- custom/journey/catalog.lua — the catalog cache, the latest rule, and the archive's view model.
--
-- Pure: no `display.*`, no `system.*`, no IO. Everything it needs arrives in the index table, so
-- every rule below is unit-tested headless (design §7.2, N-10).
--
-- Four questions it answers, and nothing else:
--   1. what does the server say exists, in which set and language, and what is each set's `latest`?
--      (merge / sets / journeys / latestId)
--   2. is what we hold on disk still what the server describes?      (staleness)
--   3. which set is the archive showing, and which sets does the bar list? (activeSet / barSets)
--   4. what does one card show?                                      (rows)
--
-- Schema v2 nests journeys in `sets[]` (issue #5); a v1 catalog (flat `latest` + `journeys`) is
-- still read as one anonymous set, so an install from before the split keeps working (§4.3
-- migration). Ids are namespaced by set and language so `index.json`, `journeys/<id>/` and
-- `thumbs/<id>.jpg` can never collide: `id = <set>__<language>__<YYYY-MM-DD[-n]>`.

local M = {}

local KEY_SEP = "__"

--- The canonical, globally unique key for one journey. `entry.id` stays the human date id that the
--- publisher and meta.json use; everything local (downloads, folders, thumbnails) is keyed by this.
function M.key(set, language, id)
  if not (set and id) then return id end
  return tostring(set) .. KEY_SEP .. tostring(language or "en") .. KEY_SEP .. tostring(id)
end

-- ------------------------------------------------------------------ cache

local function legacySet(cache)
  return {
    id = "main",
    abbr = "",
    title = "",
    latest = cache and cache.latest or nil,
    journeys = (cache and cache.journeys) or {},
  }
end

--- Replace the cache wholesale (R-3) but keep what the server omitted (an ETag, a baseUrl).
function M.merge(cache, fetched)
  local merged = {
    etag = fetched.etag or (cache and cache.etag) or nil,
    fetchedAt = fetched.fetchedAt or (cache and cache.fetchedAt) or nil,
    baseUrl = fetched.baseUrl or (cache and cache.baseUrl) or nil,
    latest = fetched.latest or (cache and cache.latest) or nil,
    langs = fetched.langs or (cache and cache.langs) or nil,
  }
  if fetched.sets then
    merged.sets = fetched.sets
    merged.journeys = nil
  elseif fetched.journeys then
    merged.journeys = fetched.journeys
    merged.sets = nil
  elseif cache then
    merged.sets = cache.sets
    merged.journeys = cache.journeys
  else
    merged.sets = {}
  end
  return merged
end

--- The catalog's sets, in authored order. A v1 flat catalog becomes one anonymous set.
function M.rawSets(index)
  local cache = index and index.catalog or nil
  if cache and type(cache.sets) == "table" and #cache.sets > 0 then return cache.sets end
  if cache and type(cache.journeys) == "table" then return { legacySet(cache) } end
  return {}
end

--- Every journey in the catalog, flattened, annotated with `set` and the canonical `key`.
function M.journeys(index, setId)
  local out = {}
  for _, set in ipairs(M.rawSets(index)) do
    if not setId or set.id == setId then
      for _, entry in ipairs(set.journeys or {}) do
        local copy = entry
        copy.set = set.id
        copy.setTitle = set.title
        copy.language = entry.language or "en"
        copy.key = M.key(set.id, copy.language, entry.id)
        out[#out + 1] = copy
      end
    end
  end
  return out
end

--- One set by id, with its raw journeys (not annotated).
function M.set(index, setId)
  for _, candidate in ipairs(M.rawSets(index)) do
    if candidate.id == setId then return candidate end
  end
  return nil
end

--- Sets for the bar: authored order, minus hidden ones, plus whether a set has something new.
function M.barSets(index)
  local all = M.rawSets(index)
  local order = M.setPrefs(index).order
  local byId, ordered = {}, {}
  for _, set in ipairs(all) do byId[set.id] = set end
  for _, id in ipairs(order) do
    if byId[id] then ordered[#ordered + 1] = byId[id] byId[id] = nil end
  end
  for _, set in ipairs(all) do
    if byId[set.id] then ordered[#ordered + 1] = set byId[set.id] = nil end
  end

  local shown = M.setPrefs(index).shown
  local showAll = next(shown) == nil
  local visible = {}
  for _, set in ipairs(ordered) do
    if showAll or shown[set.id] then visible[#visible + 1] = set end
  end
  -- a user who hid everything still sees the set they are reading, or the screen is a dead end
  if #visible == 0 then
    local active = M.set(index, M.activeSet(index))
    if active then visible = { active } end
  end
  local out = {}
  for _, set in ipairs(visible) do
    -- a copy: the cache is persisted into index.json, and a derived flag must not leak into it
    out[#out + 1] = {
      id = set.id,
      abbr = set.abbr or "",
      title = set.title or "",
      latest = set.latest,
      journeys = set.journeys or {},
      isNew = M.setHasNew(index, set.id),
      count = #(set.journeys or {}),
    }
  end
  return out
end

--- `NEW` is not a count: it is "this set's latest is not complete on disk".
function M.setHasNew(index, setId)
  local latest = M.latestId(index, setId)
  if not latest then
    local set = M.set(index, setId)
    local raw = set and set.latest
    if not raw then return false end
    latest = M.key(setId, M.lang(index), raw)
  end
  local record = index and index.downloads and index.downloads[latest]
  return not (record and record.status == "complete")
end

-- ------------------------------------------------------------------ languages (issue #6)

--- The languages this catalog actually has, in a stable order (issue #6). Derived on the server and
--- carried in the catalog so the dropdown exists before anything is downloaded.
function M.langs(index)
  local cache = index and index.catalog or nil
  if cache and type(cache.langs) == "table" and #cache.langs > 0 then return cache.langs end
  local seen, out = {}, {}
  for _, entry in ipairs(M.journeys(index)) do
    local lang = entry.language or "en"
    if not seen[lang] then seen[lang] = true out[#out + 1] = lang end
  end
  table.sort(out)
  return out
end

--- The language the user is reading. Per-device state in `index.ui`, never published.
function M.lang(index)
  local ui = index and index.ui
  if ui and type(ui.lang) == "string" and ui.lang ~= "" then return ui.lang end
  return "en"
end

function M.setLang(index, lang)
  if not (index and type(lang) == "string" and lang ~= "") then return false end
  index.ui = index.ui or {}
  index.ui.lang = lang
  return true
end

-- ------------------------------------------------------------------ sets, per device (issue #5)

--- `index.ui.sets = { selected, shown = {…}, order = {…} }`, normalised on read.
function M.setPrefs(index)
  index.ui = (index and index.ui) or {}
  local prefs = index.ui.sets
  if type(prefs) ~= "table" then prefs = {} index.ui.sets = prefs end
  if type(prefs.shown) ~= "table" then prefs.shown = {} end
  if type(prefs.order) ~= "table" then prefs.order = {} end
  return prefs
end

function M.activeSet(index)
  local prefs = M.setPrefs(index)
  if prefs.selected and M.set(index, prefs.selected) then return prefs.selected end
  local first = M.rawSets(index)[1]
  return first and first.id or nil
end

function M.setActiveSet(index, setId)
  if not (index and setId and M.set(index, setId)) then return false end
  M.setPrefs(index).selected = setId
  return true
end

--- `shown` is a set of ids; an empty set means "all" (the default, and what a fresh install wants).
function M.setShown(index, ids)
  local prefs = M.setPrefs(index)
  prefs.shown = {}
  for _, id in ipairs(ids or {}) do prefs.shown[id] = true end
  return prefs
end

--- Persist a bar order as a list of set ids.
function M.setOrder(index, ids)
  local prefs = M.setPrefs(index)
  prefs.order = {}
  for _, id in ipairs(ids or {}) do prefs.order[#prefs.order + 1] = id end
  return prefs
end

function M.isShown(index, setId)
  local shown = M.setPrefs(index).shown
  return next(shown) == nil or shown[setId] == true
end

-- ------------------------------------------------------------------ latest / find

--- `latest` is per set *and* per language: a set's latest only counts when it is in the language
--- being read, and only within the set being read (issue #5, issue #6).
function M.latestId(index, setId)
  local activeSet = setId or M.activeSet(index)
  local set = M.set(index, activeSet)
  local latest = set and set.latest or nil
  if not latest then return nil end
  local lang = M.lang(index)
  for _, entry in ipairs(M.journeys(index, activeSet)) do
    if entry.id == latest and entry.language == lang then return entry.key end
  end
  return nil
end

--- Find by canonical key. A bare date id is still accepted for callers that kept the v1 habit; it
--- only resolves when the id is unambiguous.
function M.find(index, id)
  if id == nil then return nil end
  local fallback = nil
  for _, entry in ipairs(M.journeys(index)) do
    if entry.key == id then return entry end
    if entry.id == id then
      if fallback then return nil end   -- ambiguous across sets/languages
      fallback = entry
    end
  end
  return fallback
end

function M.isLatest(index, key)
  return key ~= nil and M.latestId(index) == key
end

-- ------------------------------------------------------------------ staleness (R-55, §4.2)

local ROLES = { "meta", "html", "mp4", "thumb" }

-- `catalog.json` is authoritative for bytes and hashes; a journey on disk that disagrees is
-- `stale`: still playable, never silently claimed to be what the server sells.
function M.isStale(entry, record)
  if not (entry and record and record.files) then return false end
  local catalogFiles = entry.files or {}
  for _, role in ipairs(ROLES) do
    local remote = catalogFiles[role]
    local local_ = record.files[role]
    if remote and local_ then
      if tonumber(remote.bytes) ~= tonumber(local_.bytes) then return true end
      if remote.sha256 and local_.sha256 and remote.sha256 ~= local_.sha256 then return true end
    elseif remote and not local_ and role ~= "thumb" then
      return true
    end
  end
  return false
end

--- The newest complete download in the active set and language, so a deleted `latest` does not look
--- like a downgrade (design §6.4).
function M.newestComplete(index)
  local best, bestDate = nil, nil
  local lang = M.lang(index)
  local activeSet = M.activeSet(index)
  for key, record in pairs((index and index.downloads) or {}) do
    local entry = M.find(index, key)
    -- only the language being read: falling back across languages would show a Japanese reader an
    -- English journey and call it theirs (issue #6). A record with no catalog entry keeps counting —
    -- the index can describe a journey the catalog no longer lists.
    local sameLanguage = (entry == nil) or entry.language == lang
    local sameSet = (entry == nil) or entry.set == activeSet
    if record.status == "complete" and sameLanguage and sameSet then
      local date = record.date or key
      if not bestDate or date > bestDate then best, bestDate = key, date end
    end
  end
  return best
end

function M.completeCount(index)
  local count = 0
  for _, record in pairs((index and index.downloads) or {}) do
    if record.status == "complete" then count = count + 1 end
  end
  return count
end

--- Is any transfer running or waiting? The set bar is locked while this is true (issue #5).
function M.busyCount(index, options)
  options = options or {}
  local downloads = (index and index.downloads) or {}
  local count = 0
  for _, record in pairs(downloads) do
    if record.status == "downloading" or record.status == "verifying" then count = count + 1 end
  end
  for _ in pairs(options.queue or {}) do count = count + 1 end
  return count
end

-- ------------------------------------------------------------------ rows (design §7.2)

--- @param index table          the index (cache + downloads + entitlement)
--- @param options table        { entitled = bool, queue = {ids}, progress = {[id]=0..1} }
function M.rows(index, options)
  options = options or {}
  local entitled = options.entitled == true
  local queue = options.queue or {}
  local progress = options.progress or {}
  local downloads = (index and index.downloads) or {}
  local rows = {}

  local activeLang = M.lang(index)
  local activeSet = M.activeSet(index)
  for _, entry in ipairs(M.journeys(index, activeSet)) do
    if entry.language == activeLang then
      local record = downloads[entry.key]
      local state
      -- a running transfer is `downloading` even though it is also the head of the queue; only a
      -- *waiting* journey is `queued` (this ordering was reversed, which made the progress bar
      -- unreachable and every live download show QUEUED)
      if record and record.status == "downloading" then
        state = "downloading"
      elseif queue[entry.key] then
        state = "queued"
      elseif record and record.status == "verifying" then
        state = "downloading"
      elseif record and record.status == "complete" then
        state = M.isStale(entry, record) and "stale" or "complete"
      elseif record and record.status == "failed" then
        state = "failed"
      elseif record and (record.status == "pending" or record.status == "partial") then
        state = "available"
      else
        state = (entitled or entry.free or M.isLatest(index, entry.key)) and "available" or "locked"
      end

      rows[#rows + 1] = {
        id = entry.key,
        key = entry.key,
        rawId = entry.id,
        set = entry.set,
        setTitle = entry.setTitle,
        language = entry.language,
        date = entry.date or entry.id,
        title = entry.title or entry.id,
        subtitle = entry.subtitle or "",
        latest = M.isLatest(index, entry.key),
        free = entry.free == true,
        durationSec = entry.durationSec,
        state = state,
        progress = progress[entry.key] or 0,
        bytes = entry.files and entry.files.mp4 and tonumber(entry.files.mp4.bytes) or 0,
        downloadedBytes = (record and record.bytesDownloaded) or 0,
        thumbPath = (entry.files and entry.files.thumb) and entry.files.thumb.path or nil,
        error = record and record.lastError or nil,
      }
    end
  end

  return rows
end

--- Only the rows that changed, so a progress tick repaints one card (design §7.3).
function M.diffRows(before, after)
  local changed = {}
  local byId = {}
  for _, row in ipairs(before or {}) do byId[row.id] = row end
  for _, row in ipairs(after or {}) do
    local old = byId[row.id]
    if not old
      or old.state ~= row.state
      or old.progress ~= row.progress
      or old.title ~= row.title then
      changed[#changed + 1] = row
    end
  end
  return changed
end

return M
