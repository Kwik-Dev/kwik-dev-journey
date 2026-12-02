-- custom/journey/catalog.lua — the catalog cache, the latest rule, and the archive's view model.
--
-- Pure: no `display.*`, no `system.*`, no IO. Everything it needs arrives in the index table, so
-- every rule below is unit-tested headless (design §7.2, N-10).
--
-- Three questions it answers, and nothing else:
--   1. what does the server say exists, and which one is `latest`?   (merge / latestId)
--   2. is what we hold on disk still what the server describes?      (staleness)
--   3. what does one card show?                                      (rows)

local M = {}

-- ------------------------------------------------------------------ cache

function M.merge(cache, fetched)
  local merged = {
    etag = fetched.etag or (cache and cache.etag) or nil,
    fetchedAt = fetched.fetchedAt or (cache and cache.fetchedAt) or nil,
    latest = fetched.latest or (cache and cache.latest) or nil,
    baseUrl = fetched.baseUrl or (cache and cache.baseUrl) or nil,
    journeys = fetched.journeys or (cache and cache.journeys) or {},
  }
  return merged
end

function M.journeys(index)
  local cache = index and index.catalog or nil
  return (cache and cache.journeys) or {}
end

function M.latestId(index)
  local cache = index and index.catalog or nil
  return cache and cache.latest or nil
end

function M.find(index, id)
  for _, entry in ipairs(M.journeys(index)) do
    if entry.id == id then return entry end
  end
  return nil
end

function M.isLatest(index, id)
  return id ~= nil and M.latestId(index) == id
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

--- The newest complete download, so a deleted `latest` does not look like a downgrade (design §6.4).
function M.newestComplete(index)
  local best, bestDate = nil, nil
  for id, record in pairs((index and index.downloads) or {}) do
    if record.status == "complete" then
      local date = record.date or id
      if not bestDate or date > bestDate then best, bestDate = id, date end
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

  for _, entry in ipairs(M.journeys(index)) do
    local record = downloads[entry.id]
    local state
    -- a running transfer is `downloading` even though it is also the head of the queue; only a
    -- *waiting* journey is `queued` (this ordering was reversed, which made the progress bar
    -- unreachable and every live download show QUEUED)
    if record and record.status == "downloading" then
      state = "downloading"
    elseif queue[entry.id] then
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
      state = (entitled or entry.free or M.isLatest(index, entry.id)) and "available" or "locked"
    end

    rows[#rows + 1] = {
      id = entry.id,
      date = entry.date or entry.id,
      title = entry.title or entry.id,
      subtitle = entry.subtitle or "",
      latest = M.isLatest(index, entry.id),
      free = entry.free == true,
      durationSec = entry.durationSec,
      state = state,
      progress = progress[entry.id] or 0,
      bytes = entry.files and entry.files.mp4 and tonumber(entry.files.mp4.bytes) or 0,
      downloadedBytes = (record and record.bytesDownloaded) or 0,
      thumbPath = (entry.files and entry.files.thumb) and entry.files.thumb.path or nil,
      error = record and record.lastError or nil,
    }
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
