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

-- allowLocalPage(self, p, UI) — a Kwik `layer_web` view is created and loaded inside `create`, so the
-- Android file-access flag cannot be set before that first load: the page has already failed with
-- `net::ERR_ACCESS_DENIED` by the time we get here. Turn the flag on and issue the same request
-- again. The flag itself, and why it is needed, are in custom/journey/web_access.lua.
local function allowLocalPage(self, p, UI)
  local obj = self.obj
  if not (obj and obj.request) then return end
  local webAccess = require("custom.journey.web_access")
  if not webAccess.allow(obj) then return end
  webAccess.open(obj, (p.dirPrefix or UI.props.wwwDir or "") .. p.url,
    p.baseDir or UI.props.systemDir)
end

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
    -- `base` is nil for the plain bundle case, where the layer's own props already say everything;
    -- the override is applied only when a caller asked for another directory.
    local base = p.baseDir
    local props = UI.props
    local savedSystemDir, savedDir = props.systemDir, props[dirKey]
    if base then
      props.systemDir, props[dirKey] = base, (p.dirPrefix or "")
    end
    local okCall, err = pcall(create, self, UI)
    props.systemDir, props[dirKey] = savedSystemDir, savedDir
    if not okCall then error(err, 0) end

    if dirKey == "wwwDir" then
      allowLocalPage(self, p, UI)
    end
  end

  -- Issue #3 — a Kwik page that is hidden and shown again does not re-run its layers' `create`
  -- (measured: create, create, show, show, hide, hide, show, show — the scene is reused, only the
  -- show/hide phases fire). `layer_video.didHide` nils the object it made, and `layer_video.create`
  -- had removed the authored placeholder when it first built the movie, so on the way back there is
  -- neither a movie nor a slot to put one in: the latest page came back blank.
  --
  -- Rebuild both, in that order, from the layer's own `didShow` — early enough that any component
  -- which arms a tap or measures the layer afterwards (pageLayout does) sees the real object.
  local didShow = class.didShow
  class.didShow = function(self, UI)
    local p = self.properties or {}
    if p.baseDir and self.obj == nil and UI and UI.sceneGroup then
      local target = p.target
      if target and UI.sceneGroup[target] == nil and UI.book and UI.page then
        local okLayout, layout = pcall(require, "App." .. tostring(UI.book) .. ".components."
          .. tostring(UI.page) .. ".layers." .. target)
        if okLayout and type(layout) == "table" and type(layout.create) == "function" then
          local ok, err = pcall(function() layout:create(UI) end)
          print(string.format("[journey] layers recreated the %s slot ok=%s%s", tostring(target),
            tostring(ok), ok and "" or (" err=" .. tostring(err))))
        end
      end
      local ok, err = pcall(function() self:create(UI) end)
      print(string.format("[journey] layers recreated %s on show ok=%s%s", tostring(target),
        tostring(ok), ok and "" or (" err=" .. tostring(err))))
    end
    if didShow then return didShow(self, UI) end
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
