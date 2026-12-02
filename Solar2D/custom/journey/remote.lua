-- custom/journey/remote.lua — the only module that talks to the network.
--
-- Two jobs, and they are different shapes (design §10.2):
--   * the catalog is small and conditional: GET with `If-None-Match`, 304 means "keep yours";
--   * media is big and resumable: a `.part` file in Application Support, appended in ≤ 4 MB reads,
--     with `Range` + `If-Range` when the file already has bytes (R-58, T-3.7).
--
-- Timeouts are per role and explicit, because `network.download`'s default is a 30 s *idle*
-- timeout and says nothing about a 34 MB clip (C-13).

local paths = require("custom.journey.paths")

local M = {}

function M.new(deps)
  deps = deps or {}
  local network_ = deps.network or network
  local json_ = deps.json or require("json")
  local self = { network = network_, json = json_, handles = {} }
  setmetatable(self, { __index = M })
  return self
end

local function headers_table(raw)
  local out = {}
  for key, value in pairs(raw or {}) do
    if type(key) == "string" then out[key] = value end
  end
  return out
end

-- ------------------------------------------------------------------ catalog

--- GET /v1/catalog. `onDone(ok, catalog, etagOrNote, err)`.
-- 304 → onDone(true, nil, "not_modified"), so the caller keeps what it has.
function self_fetchCatalog(self, options, onDone)
  local request = {
    url = options.url,
    method = "GET",
    headers = headers_table({ ["Accept"] = "application/json", ["If-None-Match"] = options.etag }),
    timeout = options.timeoutMs or 15000,
  }

  local function listener(event)
    if event.isError then
      return onDone(false, nil, "network", tostring(event.status))
    end
    if event.status == 304 or (event.status == 200 and event.bytes == 0 and options.etag) then
      return onDone(true, nil, "not_modified")
    end
    if event.status ~= 200 then
      return onDone(false, nil, "http", tostring(event.status))
    end
    local ok, decoded = pcall(self.json.decode, event.response)
    if not ok or type(decoded) ~= "table" then
      return onDone(false, nil, "corrupt", "catalog is not JSON")
    end
    if decoded.schemaVersion ~= 1 then
      -- R-56: a newer catalog is listed but never downloaded from
      return onDone(false, decoded, "schema", "schema " .. tostring(decoded.schemaVersion))
    end
    onDone(true, decoded, event.responseHeaders and event.responseHeaders["etag"] or nil)
  end

  local handle, err = self.network.request(request.url, "GET", listener, request)
  if not handle then
    return onDone(false, nil, "network", tostring(err))
  end
  return handle
end

-- ------------------------------------------------------------------ media

--- Download one file into Application Support, resuming when a `.part` already exists.
-- `onDone(ok, { bytes = n, name = …, resumable = bool }, note, err)`
function self_download(self, options, onDone)
  local target = options.role and paths.rolePath(options.id, options.role) or options.relative
  local partial = paths.partial(target)
  local already = paths.size(partial) or 0
  local expected = tonumber(options.bytes)

  -- A `.part` that is already the whole object is a commit, not a transfer.
  if already > 0 and expected and already == expected then
    return onDone(true, { bytes = already, name = target, resumable = false }, "already_complete")
  end

  local headers = headers_table(options.headers)
  if already > 0 and options.etag then
    headers["Range"] = "bytes=" .. already .. "-"
    headers["If-Range"] = options.etag
  end

  -- network.download writes a whole file; anything with an offset or a big body goes through the
  -- chunked path so a kill costs the missing tail, never the finished head.
  if already > 0 or (expected and expected > (options.chunkThreshold or 8 * 1024 * 1024)) then
    return self:_chunked(options, onDone, target, partial, already)
  end

  local function listener(event)
    if event.phase == "began" then
      if options.onBegan then options.onBegan() end
    elseif event.phase == "progress" then
      if options.onProgress then
        local total = event.bytesEstimated or expected or 0
        local transferred = event.bytesTransferred or 0
        options.onProgress(transferred, total)
      end
    elseif event.phase == "ended" then
      if event.isError or (expected and event.total and event.total ~= expected) then
        return onDone(false, { name = target }, "network", "transfer incomplete")
      end
      paths.remove(target)
      local renamed, err = paths.rename(partial, target)
      if not renamed then return onDone(false, { name = target }, "commit", err) end
      onDone(true, { bytes = paths.size(target) or 0, name = target }, nil)
    elseif event.phase == "cancelled" then
      onDone(false, { name = target, partial = partial }, "cancelled")
    end
  end

  local handle = self.network.download(options.url, "GET", listener, partial,
    options.baseDir or system.ApplicationSupportDirectory, headers)
  if not handle then
    return onDone(false, nil, "network", "network.download refused the request")
  end
  self.handles[#self.handles + 1] = handle
  return handle
end

--- Append-only transfer with `Range`, so the file on disk is always what was received.
function self_chunked(self, options, onDone, target, partial, already)
  local total = tonumber(options.bytes) or 0
  local chunk = (options.chunkBytes or (4 * 1024 * 1024))
  local offset = already

  if offset == 0 then paths.remove(partial) end

  local function step()
    if total > 0 and offset >= total then
      paths.remove(target)
      local ok, err = paths.rename(partial, target)
      if not ok then return onDone(false, { name = target }, "commit", err) end
      return onDone(true, { bytes = paths.size(target) or 0, name = target, resumable = true }, nil)
    end

    local headers = headers_table(options.headers)
    if offset > 0 then headers["Range"] = "bytes=" .. offset .. "-" end
    if options.etag then headers["If-Range"] = options.etag end

    local function listener(event)
      if event.isError then
        return onDone(false, { name = target, partial = partial }, "network",
          tostring(event.status))
      end
      if event.status == 416 then
        -- nothing left to send: the tail we hold is the whole object
        paths.remove(target)
        local ok, err = paths.rename(partial, target)
        if not ok then return onDone(false, { name = target }, "commit", err) end
        return onDone(true, { bytes = paths.size(target) or 0, name = target }, nil)
      end
      if event.status ~= 200 and event.status ~= 206 then
        return onDone(false, { name = target, partial = partial }, "http", tostring(event.status))
      end
      if event.status == 200 and offset > 0 then
        -- the object changed under us (If-Range refused): start over rather than glue two versions
        offset = 0
        paths.remove(partial)
      end
      if event.response and #event.response > 0 then
        -- append: read what is there, then write it back with the new bytes
        local existing = paths.read(partial) or ""
        local written, err = paths.write(partial, existing .. event.response)
        if not written then
          return onDone(false, { name = target }, "space", err)
        end
        offset = offset + #event.response
      end
      if options.onProgress then options.onProgress(offset, total) end
      timer.performWithDelay(0, step)
    end

    local handle = self.network.request(options.url, "GET", listener,
      { headers = headers, timeout = options.timeoutMs, body = nil })
    if not handle then
      return onDone(false, { name = target, partial = partial }, "network", "request refused")
    end
    self.handles[#self.handles + 1] = handle
  end

  step()
end

function self_cancel(self)
  for _, handle in ipairs(self.handles) do
    pcall(function() self.network.cancel(handle) end)
  end
  self.handles = {}
end

-- ------------------------------------------------------------------ thumbnails (public, R-54)

function self_fetchThumb(self, options, onDone)
  if not options.url then return onDone(false, nil, "absent") end
  local relative = paths.thumbnail(options.id)
  if (paths.size(relative) or 0) > 0 then
    return onDone(true, { name = relative }, "cached")
  end
  local function listener(event)
    if event.phase == "ended" and not event.isError then
      return onDone(true, { name = relative }, nil)
    elseif event.phase == "ended" then
      onDone(false, nil, "network")
    end
  end
  local handle = self.network.download(options.url, "GET", listener, paths.join(paths.THUMBS_DIR(),
    options.id .. ".jpg.part"), system.ApplicationSupportDirectory)
  if not handle then return onDone(false, nil, "network") end
  return handle
end

-- ------------------------------------------------------------------ dispatch

M.fetchCatalog = self_fetchCatalog
M.download = self_download
M._chunked = self_chunked
M.cancel = self_cancel
M.fetchThumb = self_fetchThumb

return M
