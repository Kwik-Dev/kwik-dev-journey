-- custom/journey/bundled_media.lua — stage the page's bundled movie and report out of the app bundle.
--
-- Android has no literal `system.ResourceDirectory` (the files sit inside the APK) and Solar2D
-- documents the ban on reading certain types from it by the file-I/O APIs — `.html`, `.htm`, `.3gp`,
-- `.m4v`, `.mp4`, `.png`, `.jpg`, `.ttf` (guide: *readWriteFiles* → "Android File Restrictions").
-- `native.newVideo` and `native.newWebView` are file-I/O consumers, so the `latest` page's two
-- *embedded* slots cannot open their bundled files on Android:
--
--   ERROR: video file not found : App/journey/assets/videos/journey-cloud-sandbox.mp4
--
-- The documented workaround is to ship a copy whose extension the I/O layer accepts — `X.mp4.txt` —
-- and copy it into a writable directory as `X.mp4` on first use. `Scripts/device_build.sh twins`
-- makes those twins, and `build.settings` swaps them for the originals in an Android bundle (the
-- originals stay on iOS, which can read them, so the twins are excluded there).
--
-- Without a twin — a fresh clone, the Simulator before `twins`, iOS — `placement()` returns nil and
-- the callers keep the resource path they always used. Nothing here can stop a platform that works
-- from working; it can only add the one Android needs.
--
-- Both slots land in Application Support: the movie there is decoded by MediaPlayer (measured on the
-- A25 — `getVideoWidth` 1920), and the report there is read by the WebView once
-- `setAllowFileAccess` is switched back on (Android 30+ defaults it off; `native_dir.wrap` sets it,
-- and that is what turns the same `ERR_ACCESS_DENIED` into a rendered page). Downloaded journeys
-- never come through here: their media is already in Application Support under `journeys/<id>/`.

local M = {}

--- One entry per native slot.
--   `rel`    where the staged copy lands under `base`
--   `prefix` what replaces that layer's `assetDir`/`wwwDir`, so the authored `url` is untouched
--   `base`   "support" (ApplicationSupportDirectory) or "documents" (DocumentsDirectory)
M.FILES = {
  video = {
    res = "App/journey/assets/videos/journey-cloud-sandbox.mp4",
    rel = "embedded/videos/journey-cloud-sandbox.mp4",
    prefix = "embedded/",
    base = "support",
  },
  web = {
    res = "App/journey/assets/www/journey-cloud-sandbox.html",
    rel = "embedded/www/journey-cloud-sandbox.html",
    prefix = "embedded/www/",
    base = "support",
  },
}

--- slot -> true once the staged copy is in place; nil means "use the resource path".
M._staged = {}

--: 64 KB: the movie is 32 MB and a phone should not hold it in a Lua string to copy it.
local CHUNK = 64 * 1024

local function base_constant(kind)
  if kind == "documents" then return system.DocumentsDirectory end
  return system.ApplicationSupportDirectory
end

--- baseDir(slot) -> the Solar2D directory constant that slot's layer must be bound to.
function M.baseDir(slot)
  local spec = M.FILES[slot]
  return spec and base_constant(spec.base) or nil
end

--- abs(rel, kind) -> absolute path, built from the directory rather than the file.
-- `pathForFile(nil, base)` is the documented way to ask for the directory itself (the file may not
-- exist yet, and a missing file makes `pathForFile(name, base)` return nil).
local function abs(rel, kind)
  local root = system.pathForFile(nil, base_constant(kind))
  if not root then return nil end
  return (root:gsub("[/\\]+$", "")) .. "/" .. rel
end

local function file_size(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local size = handle:seek("end")
  handle:close()
  return size
end

--- mkdirs(rel, kind) -> true | nil — create every missing parent of `rel`.
local function mkdirs(rel, kind)
  local parent = rel:match("^(.*)/[^/]+$")
  if not parent then return true end
  local built = ""
  for piece in parent:gmatch("[^/]+") do
    built = (built == "") and piece or (built .. "/" .. piece)
    local path = abs(built, kind)
    if not path then return nil end
    if not lfs.attributes(path) then
      local ok, err = pcall(lfs.mkdir, path)
      if not ok then return nil, tostring(err) end
    end
  end
  return true
end

--- copy_staged(spec, log) -> bytes staged | nil
local function copy_staged(spec, log)
  local dest = abs(spec.rel, spec.base)
  if not dest then
    log("bundled_media: no %s directory to write into", spec.base)
    return nil
  end
  local existing = file_size(dest)
  if existing then return existing end

  -- The twin, not the original: that is the whole point of the rename.
  local src = system.pathForFile(spec.res .. ".txt", system.ResourceDirectory)
  if not src then
    log("bundled_media: no %s.txt in the bundle — keeping the bundled path", tostring(spec.res))
    return nil
  end

  local reader = io.open(src, "rb")
  if not reader then
    log("bundled_media: cannot open %s", tostring(src))
    return nil
  end
  local total = reader:seek("end") or 0
  reader:seek("set", 0)

  local okDirs, errDirs = mkdirs(spec.rel, spec.base)
  if not okDirs then
    reader:close()
    log("bundled_media: cannot create the %s folder: %s", spec.rel, tostring(errDirs))
    return nil
  end

  local writer = io.open(dest, "wb")
  if not writer then
    reader:close()
    log("bundled_media: cannot open %s for writing", tostring(dest))
    return nil
  end

  local copied = 0
  while true do
    local chunk = reader:read(CHUNK)
    if not chunk then break end
    if not writer:write(chunk) then
      reader:close()
      writer:close()
      os.remove(dest)
      log("bundled_media: write failed at %d/%d bytes", copied, total)
      return nil
    end
    copied = copied + #chunk
  end
  reader:close()
  writer:close()

  -- A truncated copy on a full disk is worse than a missing one: it would be played/parsed as if it
  -- were whole, so a short copy is deleted rather than kept.
  local written = file_size(dest) or 0
  if written ~= total then
    os.remove(dest)
    log("bundled_media: %s copied %d of %d bytes — discarded", spec.rel, written, total)
    return nil
  end
  return written
end

--- ensure(log) -> nil. Stage every slot once per process; cheap when the copies exist.
function M.ensure(log)
  if M._done then return end
  M._done = true
  log = log or function() end

  for key, spec in pairs(M.FILES) do
    local bytes = copy_staged(spec, log)
    if bytes then
      M._staged[key] = true
      log("bundled_media: %s staged (%d bytes) at %s/%s", key, bytes, spec.base, spec.rel)
    end
  end
end

--- placement(slot) -> { baseDir, dirPrefix } | nil — where the layer must look instead of the bundle.
function M.placement(slot)
  local spec = M.FILES[slot]
  if spec and M._staged[slot] then
    return { baseDir = base_constant(spec.base), dirPrefix = spec.prefix }
  end
  return nil
end

--- staged(slot) -> the staged path relative to its base, or nil (tests, diagnostics).
function M.staged(slot)
  local spec = M.FILES[slot]
  if spec and M._staged[slot] then
    return spec.rel
  end
  return nil
end

return M
