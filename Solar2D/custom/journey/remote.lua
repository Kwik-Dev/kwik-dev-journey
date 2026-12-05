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

local function log_note(fmt, ...)
  print("[journey] " .. string.format(fmt, ...))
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
    if decoded.schemaVersion ~= 1 and decoded.schemaVersion ~= 2 then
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
local function with_token(url, token)
  if not token or token == "" then return url end
  return url .. (url:find("?") and "&" or "?") .. "t=" .. token
end

function self_download(self, options, onDone)
  local target = options.role and paths.rolePath(options.id, options.role) or options.relative
  local partial = options.tempName or paths.partial(target)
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

  -- KNOWN-ISSUES §18: neither `network.request` (no callback for a 206) nor a chunked
  -- `network.download` (the file is not on disk when the event fires) works on this build, so a
  -- transfer is one `network.download` and a killed one restarts from zero. The ledger still tells
  -- the truth: pending → retry → complete. `options.preferChunked` keeps the append path reachable
  -- for a device run without pretending it is the default here.
  if already > 0 and not options.preferChunked then
    log_note("resume unsupported on this build — restarting %s from zero", tostring(target))
    paths.remove(partial)
    already = 0
  end
  if options.preferChunked and (already > 0 or (expected and expected > (options.chunkThreshold
      or 8 * 1024 * 1024))) then
    return self:_chunked(options, onDone, target, partial, already)
  end

  local function listener(event)
    if options.debug then
      print(string.format("[journey] dl phase=%s status=%s error=%s transferred=%s total=%s",
        tostring(event.phase), tostring(event.status), tostring(event.isError),
        tostring(event.bytesTransferred), tostring(event.total)))
    end
    if event.phase == "began" then
      if options.onBegan then options.onBegan() end
    elseif event.phase == "progress" then
      if options.onProgress then
        local total = event.bytesEstimated or expected or 0
        local transferred = event.bytesTransferred or 0
        options.onProgress(transferred, total)
      end
    elseif event.phase == "ended" then
      -- Solar2D does NOT set `isError` for an HTTP error status: a 403 arrives as
      -- `phase=ended status=403 error=false transferred=9 total=nil`. The old guard only looked at
      -- `isError` and at a non-nil `total`, so a 9-byte "forbidden" body walked on into the commit,
      -- `paths.rename` found no `.part`, and the store reported `note=commit` — a rename bug that did
      -- not exist (KNOWN-ISSUES §32). The status is the only honest verdict here.
      local status = tonumber(event.status)
      if event.isError then
        return onDone(false, { name = target, status = status }, "network", "transfer failed")
      end
      if status and status ~= 200 and status ~= 206 then
        -- A 4xx is an answer, not a hiccup: 3 retries of a 403 waste 8 s and bury the one number a
        -- support log needed. 408/429 and every 5xx stay retryable.
        local terminal = status >= 400 and status < 500 and status ~= 408 and status ~= 429
        return onDone(false, { name = target, status = status, terminal = terminal },
          terminal and "http" or "network", "status " .. status)
      end
      if expected and event.total and event.total ~= expected then
        return onDone(false, { name = target }, "network", "transfer incomplete")
      end
      paths.mkdir(target:match("^(.*)/[^/]+$") or "")
      paths.remove(target)
      local renamed, err = paths.rename(partial, target)
      if not renamed then return onDone(false, { name = target }, "commit", err) end
      onDone(true, { bytes = paths.size(target) or 0, name = target }, nil)
    elseif event.phase == "cancelled" then
      onDone(false, { name = target, partial = partial }, "cancelled")
    end
  end

  paths.mkdir(partial:match("^(.*)/[^/]+$") or "")
  local handle = self.network.download(with_token(options.url, options.token), "GET", listener, partial,
    options.baseDir or system.ApplicationSupportDirectory, headers)
  if not handle then
    return onDone(false, nil, "network", "network.download refused the request")
  end
  self.handles[#self.handles + 1] = handle
  return handle
end

--- Append-only transfer with `Range`, so the file on disk is always what was received.
-- Each window is fetched with `network.download` (which does work here) into a chunk file, then
-- appended and deleted: `network.request` never called its listener back for a 206 in this build
-- (KNOWN-ISSUES §18), and the whole point of the chunk is to bound memory, not to stream into it.
function self_chunked(self, options, onDone, target, partial, already)
  local total = tonumber(options.bytes) or 0
  local chunk = (options.chunkBytes or (4 * 1024 * 1024))
  local offset = already
  local chunkFile = partial .. ".chunk"

  if offset == 0 then paths.remove(partial) end

  local function finish()
    paths.remove(chunkFile)
    paths.mkdir(target:match("^(.*)/[^/]+$") or "")
    paths.remove(target)
    local ok, err = paths.rename(partial, target)
    if not ok then return onDone(false, { name = target }, "commit", err) end
    onDone(true, { bytes = paths.size(target) or 0, name = target, resumable = true }, nil)
  end

  local function step()
    if total > 0 and offset >= total then return finish() end

    local last = chunk - 1
    if total > 0 and offset + last >= total then last = total - offset - 1 end
    local headers = headers_table(options.headers)
    headers["Range"] = "bytes=" .. offset .. "-" .. (offset + last)

    paths.remove(chunkFile)
    local function listener(event)
      if event.phase ~= "ended" then return end
      paths.mkdir(partial:match("^(.*)/[^/]+$") or "")
      local got = paths.read(chunkFile)
      paths.remove(chunkFile)
      if event.isError or not got or #got == 0 then
        return onDone(false, { name = target, partial = partial }, "network",
          tostring(event.status))
      end
      local existing = paths.read(partial) or ""
      local written, err = paths.write(partial, existing .. got)
      if not written then
        return onDone(false, { name = target }, "space", err)
      end
      offset = offset + #got
      if options.onProgress then options.onProgress(offset, total) end
      if total > 0 and offset > total then
        return onDone(false, { name = target, partial = partial }, "http", "server sent too much")
      end
      timer.performWithDelay(0, step)
    end

    local handle = self.network.download(options.url, "GET", listener, chunkFile,
      options.baseDir or system.ApplicationSupportDirectory, { headers = headers })
    if not handle then
      return onDone(false, { name = target, partial = partial }, "network", "download refused")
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
  paths.mkdir(paths.THUMBS_DIR())
  local staging = relative .. ".part"
  paths.remove(staging)

  local function listener(event)
    if event.phase ~= "ended" then return end
    if event.isError then return onDone(false, nil, "network") end
    -- `network.download` staged into its own `download-<uuid>` and only renamed to `staging` when
    -- the transfer ended, so the commit is one more rename — same rule as a journey file (R-10).
    local bytes = paths.size(staging) or 0
    if bytes == 0 then return onDone(false, nil, "empty") end
    paths.remove(relative)
    local ok, err = paths.rename(staging, relative)
    if not ok then return onDone(false, nil, "commit", err) end
    onDone(true, { name = relative, bytes = bytes }, nil)
  end

  local handle = self.network.download(options.url, "GET", listener, staging,
    system.ApplicationSupportDirectory)
  if not handle then return onDone(false, nil, "network") end
  self.handles[#self.handles + 1] = handle
  return handle
end

-- ------------------------------------------------------------------ dispatch (methods on the instance)

M.fetchCatalog = self_fetchCatalog
M.download = self_download
M._chunked = self_chunked
M.cancel = self_cancel
M.fetchThumb = self_fetchThumb

return M
