-- custom/journey/paths.lua — every filesystem fact the store needs, in one place.
--
-- `R-62`: durable downloads live in `system.ApplicationSupportDirectory`; only reconstructible
-- intermediates may use Caches. Nothing here ever writes into the app bundle (`system.ResourceDirectory`)
-- — that is read-only on a device.
--
-- Headless: this module touches `system`, `io`, `os` and `lfs`, and takes those through the module
-- table so a test can hand it a temp directory (design §17). Every function takes a `root` that is
-- a *relative* path inside Application Support; nothing escapes it.

local M = {}

-- overridable for tests: `paths.deps = { system = ..., io = ..., os = ..., lfs = ... }`
function M.deps()
  return M._deps or { system = system, io = io, os = os, lfs = lfs }
end

function M.setDeps(deps)
  M._deps = deps
end

local function split(rel)
  local parts = {}
  for piece in tostring(rel):gmatch("[^/]+") do
    parts[#parts + 1] = piece
  end
  return parts
end

function M.join(...)
  local parts = {}
  for i = 1, select("#", ...) do
    local piece = select(i, ...)
    if piece and piece ~= "" then
      parts[#parts + 1] = (tostring(piece):gsub("^/+", ""):gsub("/+$", ""))
    end
  end
  return table.concat(parts, "/")
end

function M.appPath(rel)
  local deps = M.deps()
  return deps.system.pathForFile(rel, deps.system.ApplicationSupportDirectory)
end

function M.exists(rel)
  local deps = M.deps()
  local path = M.appPath(rel)
  if not path then return false end
  local handle = deps.io.open(path, "rb")
  if not handle then return false end
  handle:close()
  return true
end

function M.size(rel)
  local deps = M.deps()
  local path = M.appPath(rel)
  if not path then return nil end
  local handle = deps.io.open(path, "rb")
  if not handle then return nil end
  local size = handle:seek("end")
  handle:close()
  return size
end

function M.read(rel)
  local deps = M.deps()
  local path = M.appPath(rel)
  if not path then return nil, "no such file" end
  local handle = deps.io.open(path, "r")
  if not handle then return nil, "open failed: " .. tostring(rel) end
  local body = handle:read("*a")
  handle:close()
  return body
end

function M.mkdir(rel)
  local deps = M.deps()
  local built = ""
  for _, piece in ipairs(split(rel)) do
    built = (built == "") and piece or (built .. "/" .. piece)
    local path = M.appPath(built)
    if path then
      local attributes = deps.lfs.attributes(path)
      if not attributes then
        deps.lfs.mkdir(path)
      elseif attributes.mode ~= "directory" then
        return nil, built .. " exists and is not a directory"
      end
    end
  end
  return true
end

function M.write(rel, body)
  local deps = M.deps()
  local parent = rel:match("^(.*)/[^/]+$")
  if parent then
    local ok, err = M.mkdir(parent)
    if not ok then return nil, err end
  end
  local path = M.appPath(rel)
  if not path then return nil, "no path for " .. rel end
  local handle = deps.io.open(path, "w")
  if not handle then return nil, "open for write failed: " .. rel end
  handle:write(body)
  handle:close()
  return true
end

function M.remove(rel)
  local deps = M.deps()
  local path = M.appPath(rel)
  if not path then return nil, "no path" end
  local ok, err, code = deps.os.remove(path)
  if not ok and code ~= 2 then return nil, tostring(err) end  -- 2 = ENOENT, already gone
  return true
end

-- `os.rename` across directories is atomic on one volume; Application Support is one volume, so
-- this is the commit step (`R-10`). The copy fallback exists for a device that says no.
function M.rename(from, to)
  local deps = M.deps()
  local source, target = M.appPath(from), M.appPath(to)
  if not (source and target) then return nil, "no path" end
  local ok, err = deps.os.rename(source, target)
  if ok then return true end
  local body, readErr = M.read(from)
  if not body then return nil, tostring(err) .. " / " .. tostring(readErr) end
  local written, writeErr = M.write(to, body)
  if not written then return nil, writeErr end
  M.remove(from)
  return true
end

function M.list(rel)
  local deps = M.deps()
  local path = M.appPath(rel)
  local names = {}
  if not path then return names end
  local ok, iterator, state = pcall(deps.lfs.dir, path)
  if not ok then return names end
  for name in iterator, state do
    if name ~= "." and name ~= ".." then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

function M.isDir(rel)
  local deps = M.deps()
  local path = M.appPath(rel)
  if not path then return false end
  local attributes = deps.lfs.attributes(path)
  return attributes ~= nil and attributes.mode == "directory"
end

-- ------------------------------------------------------------------ store-specific names

function M.INDEX_FILE() return "index.json" end
function M.JOURNEYS_DIR() return "journeys" end
function M.THUMBS_DIR() return "thumbs" end

function M.journeyDir(id) return M.join(M.JOURNEYS_DIR(), id) end
function M.thumbnail(id) return M.join(M.THUMBS_DIR(), tostring(id) .. ".jpg") end
function M.fileName(role)
  return ({ html = "journey.html", mp4 = "journey.mp4", meta = "meta.json", thumb = "thumb.jpg" })[role]
end
function M.rolePath(id, role) return M.join(M.journeyDir(id), M.fileName(role)) end

--: `<file>.part` for an in-flight transfer, `<file>.meta.part` for the meta that describes it.
function M.partial(rel) return tostring(rel) .. ".part" end

function M.stamp()
  local deps = M.deps()
  return deps.os.date("!%Y-%m-%dT%H:%M:%SZ")
end

return M
