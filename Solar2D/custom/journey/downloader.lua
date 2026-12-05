-- custom/journey/downloader.lua — the one place a journey is fetched, verified and committed.
--
-- The procedure is `flow/download.lua` (a behaviour tree); this file is the blackboard, the queue,
-- the network glue and the watchdog. Everything it writes goes through `fsm` + `index_json.save()`,
-- so `index.json` is a history a support log can be read against.
--
-- One journey at a time (R-13): a second `enqueue` waits, it does not race.

local paths = require("custom.journey.paths")
local index_json = require("custom.journey.index_json")
local catalog = require("custom.journey.catalog")
local fsm = require("custom.journey.fsm")
local bt = require("custom.journey.bt")
local flow = require("custom.journey.flow.download")
local config = require("custom.journey.config")

local M = {}

local function log(fmt, ...)
  print("[journey] " .. string.format(fmt, ...))
end

function M.new(deps)
  deps = deps or {}
  local self = {
    journey = deps.journey,
    remote = deps.remote,
    fsm = deps.fsm or fsm,
    bt = deps.bt or bt,
    flow = deps.flow or flow,
    limits = deps.limits or config.limits,
    queue = {},
    running = false,
    current = nil,
    -- `hold` stops the pump without emptying the queue (pause), `pausedId` is the journey to resume
    hold = false,
    pausedId = nil,
  }
  setmetatable(self, { __index = M })
  return self
end

-- ------------------------------------------------------------------ queue

function M.enqueue(self, id, callback)
  local journey = self.journey
  if not (journey and journey.index()) then
    if callback then callback(false, "no_index") end
    return nil, "no_index"
  end
  if self.pausedId == id then self.pausedId = nil self.hold = false end
  for _, queued in ipairs(self.queue) do
    if queued.id == id then return nil, "already_queued" end
  end
  if self.current and self.current.id == id then return nil, "already_running" end

  local entry = catalog.find(journey.index(), id)
  if not entry then
    if callback then callback(false, "unknown_id") end
    return nil, "unknown_id"
  end

  local index = journey.index()
  local record = index.downloads[id]
  local refreshing = false
  if record and record.status == "complete" then
    -- a `stale` entry is complete on disk but disagrees with the catalog: UPDATE must re-fetch it,
    -- it is not "already complete" (that made the UPDATE badge a dead button)
    if catalog.isStale(entry, record) then
      if fsm.next(record.status, "stale") then fsm.apply(record, "stale", nil, log) end
      refreshing = true
    else
      if callback then callback(true, "already_complete") end
      return nil, "already_complete"
    end
  end

  record = record or { id = id, date = entry.date or id, title = entry.title or id,
                       status = "available", files = {} }
  if record.status == "partial" then record.status = "available" end   -- §4.3's name for it
  record.entry = entry
  index.downloads[id] = record

  -- `stale` has a direct `download` edge, not `queued` (§10.8)
  if not refreshing and fsm.next(record.status, "queued") then
    fsm.apply(record, "queued", nil, log)
  end
  index_json.save(index)
  journey.stores():setQueue(self:queueMap())

  self.queue[#self.queue + 1] = { id = id, callback = callback }
  log("queue id=%s position=%d", id, #self.queue)
  self:_pump()
  return true
end

--- The queue is the *waiting* list. The running journey is represented by its record's
--- `downloading` status, not by membership here — otherwise the grid can never show progress.
function M.queueMap(self)
  local map = {}
  for _, item in ipairs(self.queue) do map[item.id] = true end
  return map
end

function M._pump(self)
  if self.hold then return end
  if self.running or #self.queue == 0 then return end
  local item = table.remove(self.queue, 1)
  self.running = true
  self:_run(item.id, item.callback)
end

-- ------------------------------------------------------------------ one journey

function M._run(self, id, callback)
  local journey = self.journey
  local index = journey.index()
  local entry = catalog.find(index, id)
  local record = index.downloads[id]
  if not (entry and record) then
    self.running = false
    self:_pump()
    return
  end

  self.current = record
  self.callback = callback
  self.story = { entry = entry, record = record, id = id, roleIndex = 1 }

  local bb = self:_blackboard(entry, record, id)
  self.bb = bb
  self.tree = flow.build(bb)
  bt.reset(self.tree)

  fsm.apply(record, "download", nil, log)
  index_json.save(index)
  journey.stores():setQueue(self:queueMap())

  self:_tick()
end

function M._blackboard(self, entry, record, id)
  local self_ = self
  local bb = {
    log = log,
    retryTimes = self.limits.maxRetries,
    retryDelays = self.limits.retryDelays,
    role = nil,
    roleFile = {},
    -- set when the server has already said "no" (a 403/404): no retry delay can change that
    terminal = false,

    is_complete = function() return record.status == "complete" end,
    entitled_or_free = function()
      local entitled = self_.journey:entitled()
      return entitled or entry.free == true or catalog.isLatest(self_.journey.index(), id)
    end,
    network_reachable = function() return self_.networkDown ~= true end,
    role_missing = function(role) return entry.files == nil or entry.files[role] == nil end,
    done = function(_, ok, note)
      if ok then fsm.apply(record, "received", nil, log); fsm.apply(record, "ok", nil, log) end
      self_:_finish(ok ~= false, note)
      return true
    end,
    fetch_thumb = function() return self_:_fetch_thumb(bb) end,
    mark_complete = function() return self_:_mark_complete(bb) end,
    sleep = function(delay, attempt)
      log("retry id=%s attempt=%d in %d ms", id, attempt, delay)
      timer.performWithDelay(delay, function() self_:_tick() end)
    end,
  }

  bb.fetch_from_offset = function() return self_:_fetch(bb, entry, record, id) end
  bb.bytes_match = function() return self_:_bytes_match(bb, entry) end
  bb.sha256_ok_when_small = function() return self_:_sha_ok(bb, entry) end
  bb.commit_and_record = function() return self_:_commit(bb, entry, record, id) end
  return bb
end

-- ------------------------------------------------------------------ actions

function M._fetch(self, bb, entry, record, id)
  local role = bb.role
  local remoteFile = entry.files[role]
  if not remoteFile then return true end   -- skipped by the tree, but be forgiving
  local relative = paths.rolePath(id, role)
  local cfg = self.journey.config()
  local url = (cfg.apiBase or "") .. "/" .. remoteFile.path
  local limit = (role == "mp4") and self.limits.mp4TimeoutMs or self.limits.htmlTimeoutMs

  self:_watchdog(limit, role, function()
    bb.failReason = "timeout"
    self.networkDown = false
    fsm.apply(record, "fail", "timeout", log)
    index_json.save(self.journey.index())
    self:_finish(false, "timeout")
  end)

  -- The Worker compares the token's `sub` to the id IN THE BUCKET PATH
  -- (`journeys/<set>/<lang>/<id>/<file>`), which is the plain id — not the namespaced key this app
  -- stores its records under (`fixtures__en__2026-01-01`). The catalog path is the authority for it.
  local pathId = tostring(remoteFile.path):match("([^/]+)/[^/]+$") or id

  log("fetch start id=%s role=%s url=%s", id, role, tostring(url))
  local client = self:remoteClient()
  client:download({
    debug = true,
    id = id,
    role = role,
    url = url,
    relative = relative,
    -- a bare name in the Application Support ROOT: network.download does not create the folder
    -- for a path, so staging happens beside index.json and the commit renames it into journeys/<id>/
    tempName = string.format("dl-%s-%s.part", tostring(id):gsub("[/\\:]", "_"), role),
    token = cfg.mediaToken and cfg.tokenFor(pathId) or nil,
    bytes = remoteFile.bytes,
    etag = remoteFile.sha256,
    timeoutMs = limit,
    onProgress = function(received, total)
      if total and total > 0 then
        self.journey.stores():setProgress(id, received / total)
      end
    end,
  }, function(ok, info, note, err)
    self:_cancelWatchdog()
    if not ok then
      self.networkDown = (note == "network")
      bb.failReason = note or "fetch_failed"
      -- the HTTP status is the one thing a support log must keep (KNOWN-ISSUES §32): `http 403` says
      -- "not allowed"; `commit` used to say "a file went missing" and sent a beta session hunting
      -- a rename bug that did not exist.
      if type(info) == "table" and info.status then
        bb.failReason = bb.failReason .. " " .. tostring(info.status)
      end
      if type(info) == "table" and info.terminal then bb.terminal = true end
      log("fetch id=%s role=%s failed note=%s err=%s", id, role, tostring(note), tostring(err))
      bt.pending(bb, bt.FAILED)
      self:_tick()
      return
    end
    bb.roleFile[role] = { bytes = info and info.bytes or (paths.size(relative) or 0) }
    -- no blanket `setProgress(1)` here: that made the meta (1 KB of the 34 MB) read 100%. The
    -- committed-bytes fraction in `_commit` is the honest number this build can observe. A
    -- `network.download` progress phase never fires here (KNOWN-ISSUES §18), so the hook above
    -- stays for platforms that do report it.
    bt.pending(bb, bt.SUCCESS)
    self:_tick()
  end)

  -- the callback is the next tick, whichever way it went
  return bt.RUNNING
end

function M._bytes_match(self, bb, entry)
  local role = bb.role
  local expected = entry.files[role] and tonumber(entry.files[role].bytes)
  local actual = paths.size(paths.rolePath(self.story.id, role))
  if not expected or not actual or expected ~= actual then
    log("verify id=%s role=%s bytes expected=%s actual=%s", tostring(self.story.id), tostring(role),
      tostring(expected), tostring(actual))
    local record = self.story.record
    fsm.apply(record, "retry", "bytes_mismatch", log)
    fsm.apply(record, "download", nil, log)
    return false
  end
  return true
end

function M._sha_ok(self, bb, entry)
  local role = bb.role
  local expected = entry.files[role] and entry.files[role].sha256
  if not expected then return true end
  local limit = self.limits.shaMaxBytes
  if (entry.files[role].bytes or 0) > limit then
    bb.roleFile[role].verified = false     -- size only, C-7: crypto.digest cannot stream
    return true
  end
  local body = paths.read(paths.rolePath(self.story.id, role))
  if not body then return false end
  local ok, digest = pcall(function() return crypto.digest(crypto.sha256, body) end)
  if not ok or not digest then
    log("verify id=%s role=%s sha256 unavailable — size only", tostring(self.story.id), tostring(role))
    bb.roleFile[role].verified = false
    return true
  end
  if digest ~= expected then
    log("verify id=%s role=%s sha256 mismatch", tostring(self.story.id), tostring(role))
    local record = self.story.record
    fsm.apply(record, "fail", "digest_mismatch", log)
    index_json.save(self.journey.index())
    return false
  end
  bb.roleFile[role].verified = true
  return true
end

function M._commit(self, bb, entry, record, id)
  local role = bb.role
  local remoteFile = entry.files[role]
  local path = paths.rolePath(id, role)
  record.files = record.files or {}
  record.files[role] = {
    name = paths.fileName(role),
    bytes = paths.size(path) or remoteFile.bytes,
    sha256 = remoteFile.sha256,
    verified = bb.roleFile[role] and bb.roleFile[role].verified == true,
  }
  if role == "mp4" then record.bytesDownloaded = record.files[role].bytes end
  index_json.save(self.journey.index())
  -- overall fraction from what is actually committed: meta+html are ~3% of a journey, the mp4 the rest
  local total, have = 0, 0
  for roleName, ref in pairs(entry.files or {}) do
    if roleName ~= "thumb" then total = total + (tonumber(ref.bytes) or 0) end
  end
  for _, ref in pairs(record.files or {}) do have = have + (tonumber(ref.bytes) or 0) end
  if total > 0 then
    -- at least 1%: the first two roles are ~2 KB of a 65 MB mp4 and `0%` reads as "stuck"
    self.journey.stores():setProgress(id, math.max(0.01, math.min(1, have / total)))
  end
  log("commit id=%s role=%s bytes=%d verified=%s progress=%d%%", id, role, record.files[role].bytes,
    tostring(record.files[role].verified), math.floor(math.min(1, total > 0 and have / total or 0) * 100))
  return true
end

--- Fire and forget: a thumbnail is shop-window artwork, not part of the journey (R-60). The tree
--- does not wait for it, so a slow or failing CDN can never hold a completed download open — and the
--- index write happens in the callback, whenever that is.
function M._fetch_thumb(self, bb)
  local entry = self.story.entry
  local thumb = entry.files and entry.files.thumb
  if not thumb then return true end
  local url = (self.journey.config().apiBase or "") .. "/" .. thumb.path
  local id = self.story.id
  local client = self:remoteClient()
  client:fetchThumb({ id = id, url = url }, function(ok, info, note)
    if ok and info then
      index_json.setThumb(self.journey.index(), id, {
        name = info.name,
        bytes = tonumber(info.bytes) or paths.size(paths.thumbnail(id)) or 0,
        fetchedAt = paths.stamp(),
      })
      index_json.save(self.journey.index())
      log("thumb id=%s ok", tostring(id))
    else
      log("thumb id=%s skipped note=%s", tostring(id), tostring(note))
    end
  end)
  return true
end

function M._mark_complete(self, bb)
  local record = self.story.record
  fsm.apply(record, "received", nil, log)
  fsm.apply(record, "ok", nil, log)
  record.downloadedAt = paths.stamp()
  index_json.save(self.journey.index())
  self.journey.stores():setIndex(self.journey.index(), { entitled = self.journey:entitled() })
  self:_finish(true, "complete")
  return true
end

-- ------------------------------------------------------------------ plumbing

function M.remoteClient(self)
  if not self._remote then
    local remote = require("custom.journey.remote")
    self._remote = remote.new{}
  end
  return self._remote
end

function M._watchdog(self, milliseconds, role, on_expire)
  self:_cancelWatchdog()
  self.watchdog = timer.performWithDelay(milliseconds, function()
    log("watchdog role=%s expired after %d ms", tostring(role), milliseconds)
    self.watchdog = nil
    on_expire()
  end)
end

function M._cancelWatchdog(self)
  if self.watchdog then
    timer.cancel(self.watchdog)
    self.watchdog = nil
  end
end

function M._tick(self)
  -- a cancelled transfer can call back after `_finish` cleared the tree
  if not self.tree then return end
  -- A network callback can land while a tick is running (and the download module may even call the
  -- listener synchronously). `again` makes that a queued re-tick instead of a lost one.
  if self.ticking then
    self.again = true
    return
  end
  repeat
    self.again = false
    self.ticking = true
    local status = bt.tick(self.tree, self.bb)
    self.ticking = false
    -- the tick that finishes the transfer clears `tree` and `bb` (`_finish`), and this loop is still
    -- running inside the callback that triggered it. Without this the *last* role — the one whose
    -- completion ends the download — walked on into `self.bb.__again` on nil and threw
    -- "attempt to index field 'bb'". Seen first on an HTML-only journey, where html is the last role.
    if not (self.tree and self.bb) then return end
    if self.bb.__again then
      self.again = true
      self.bb.__again = false
    end
    if status == bt.FAILED then
      local reason = self.bb.failReason or "procedure_failed"
      -- `give_up` is only legal from `retrying`; a first-attempt failure goes straight to `failed`
      local record = self.story.record
      fsm.apply(record, fsm.next(record.status, "give_up") and "give_up" or "fail", reason, log)
      index_json.save(self.journey.index())
      self:_finish(false, reason)
      return
    end
    if status == bt.SUCCESS then
      -- the tree finished without calling mark_complete: treat it as done rather than hang
      if self.story and self.story.record and self.story.record.status ~= "complete" then
        self:_mark_complete(self.bb)
      end
      return
    end
  until not self.again
end

function M._finish(self, ok, note)
  self:_cancelWatchdog()
  local record = self.story and self.story.record
  local id = self.story and self.story.id
  -- drop out of `current` BEFORE publishing the queue map, or the finished journey stays "queued"
  -- in the grid forever (it did: a failed download still showed QUEUED)
  self.current = nil
  if self.journey and id then
    self.journey.stores():setQueue(self:queueMap())
    self.journey.stores():setIndex(self.journey.index(), { entitled = self.journey:entitled() })
  end
  log("download id=%s result=%s note=%s", tostring(id), ok and "complete" or "failed",
    tostring(note))
  local callback = self.callback
  self.callback = nil
  self.current = nil
  self.running = false
  self.tree = nil
  self.bb = nil
  if callback then callback(ok, note, record) end
  self:_pump()
end

-- ------------------------------------------------------------------ verbs

--- Pause: suspend the running transfer back to `pending`, keep everything queued, and stop the
--- pump. `fsm` already models `downloading --suspend--> pending` (T-3.4); the network half cannot be
--- paused in place, so the transfer is cancelled and resume restarts it from zero (KNOWN-ISSUES §18).
function M.pause(self)
  if not self.current then return false, "idle" end
  self.hold = true
  local record = self.story and self.story.record
  self.pausedId = record and record.id or nil
  self:_cancelWatchdog()
  if record then
    if fsm.next(record.status, "suspend") then
      fsm.apply(record, "suspend", nil, log)
    else
      fsm.apply(record, "fail", "paused", log)   -- verifying has no `suspend` edge
    end
    index_json.save(self.journey.index())
  end
  self:remoteClient():cancel()
  log("pause id=%s -> pending (queue held, %d waiting)", tostring(self.pausedId), #self.queue)
  self:_finish(false, "paused")
  return true
end

--- Resume the paused journey: it re-enters the queue and the pump restarts.
function M.resume(self)
  local id = self.pausedId
  if not id then return false, "not_paused" end
  self.pausedId = nil
  self.hold = false
  log("resume id=%s", tostring(id))
  return self:enqueue(id)
end

--- Cancel the running transfer and empty the queue (issue #5's lock is released by this).
function M.cancelAll(self)
  self.hold = false
  self.pausedId = nil
  local queued = self.queue
  self.queue = {}
  for _, item in ipairs(queued) do
    if item.callback then item.callback(false, "cancelled") end
  end
  if self.current then
    self:cancel()
  else
    if self.journey and self.journey.stores then
      self.journey.stores():setQueue({})
    end
    log("cancel: queue emptied (%d waiting), nothing running", #queued)
  end
  return true
end

function M.cancel(self)
  self:_cancelWatchdog()
  if self.bb and self.bb.id then
    local record = self.story and self.story.record
    if record then
      -- `cancel` is only legal from `downloading`; a verifying entry goes back through `fail`
      if not fsm.next(record.status, "cancel") then
        fsm.apply(record, "fail", "cancelled", log)
      else
        fsm.apply(record, "cancel", nil, log)
      end
      index_json.save(self.journey.index())
    end
  end
  self:remoteClient():cancel()
  local id = self.story and self.story.id
  if id then
    for _, queued in ipairs(self.queue) do
      if queued.id == id and queued.callback then queued.callback(false, "cancelled") end
    end
  end
  self:_finish(false, "cancelled")
end

--- What the archive's queue row needs: is anything moving, and is it paused?
function M.state(self)
  return {
    busy = self.current ~= nil or #self.queue > 0,
    paused = self.pausedId ~= nil,
    id = self.current and self.current.id or self.pausedId,
    waiting = #self.queue,
  }
end

function M.delete(self, id, callback)
  local index = self.journey.index()
  local record = index.downloads[id]
  if not record then
    if callback then callback(false, "unknown_id") end
    return false
  end
  local dir = paths.journeyDir(id)
  local removed = 0
  for _, name in ipairs(paths.list(dir)) do
    if paths.remove(paths.join(dir, name)) then removed = removed + 1 end
  end
  paths.remove(paths.journeyDir(id))
  index.downloads[id] = nil
  index_json.setThumb(index, id, nil)
  index_json.save(index)
  self.journey.stores():setIndex(index, { entitled = self.journey:entitled() })
  log("delete id=%s files=%d", id, removed)
  if callback then callback(true, "deleted") end
  return true
end

return M
