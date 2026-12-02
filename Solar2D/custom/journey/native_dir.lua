-- custom/journey/native_dir.lua — point ONE `web`/`video` layer at a different base directory.
--
-- `layer_web` and `layer_video` (lua_modules/kwiksher/kwik/components/kwik/) resolve their file
-- through the shared app props table:
--
--   web  : obj:request(UI.props.wwwDir  .. props.url, UI.props.systemDir)
--   video: obj:load   (UI.props.assetDir .. props.url, UI.props.systemDir)
--
-- with `systemDir = system.ResourceDirectory`. Mutating `UI.props` globally would move every
-- layer (images, sprites, audio), so the override is applied per layer, per create (design §6.2).
--
-- Ordering is load-bearing: `install()` must run after `require("kwiksher.kwik")` (kwikGlobal.ROOT
-- and components.kwik.* resolve) and BEFORE the page prelude's `fullscreen.publish()`, which
-- captures the class `create` it found at that moment. See main.lua.

local M = { installed = false }

local function wrap(pathMod, dirKey)
  local ok, class = pcall(require, pathMod)
  if not ok or type(class) ~= "table" or type(class.create) ~= "function" then
    print("[journey] native_dir: cannot wrap " .. tostring(pathMod) .. ": " .. tostring(class))
    return
  end
  if class.__journeyDir then return end -- wrapped already
  class.__journeyDir = true

  local create = class.create
  class.create = function(self, UI)
    local p = self.properties or {}
    local base = p.baseDir
    if not base then
      return create(self, UI)
    end
    local props = UI.props
    local savedSystemDir, savedDir = props.systemDir, props[dirKey]
    props.systemDir, props[dirKey] = base, (p.dirPrefix or "")
    local okCall, err = pcall(create, self, UI)
    props.systemDir, props[dirKey] = savedSystemDir, savedDir
    if not okCall then error(err, 0) end
  end
end

function M.install()
  if M.installed then return end
  M.installed = true
  wrap("components.kwik.layer_web", "wwwDir")
  wrap("components.kwik.layer_video", "assetDir")
  print("[journey] native_dir installed")
end

return M
