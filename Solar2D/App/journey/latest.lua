local sceneName = ...
--
-- Required, and required *here*: the `video` / `web` class modules have to be
-- patched after `newModule` exists but before the scene instantiates them, so the
-- movie and web view hand their objects over. Everything else about this page
-- lives in custom/components/pageLayout.lua.
require("custom.fullscreen").publish(require("env").book, require("env").page, {
  video_placeholder = "video",
  web_placeholder   = "web",
})
--
-- PHASE-0 SPIKE S-0.3 (temporary): bind the two native layers to the staged Application Support
-- fixture, so the layer classes are proven to resolve under a per-layer baseDir override.
-- T-4.2 replaces this with custom.journey.layers.bind(); delete this block then.
do
  -- the actual page is the scene name's last segment, NOT env.page (that is only the boot page;
  -- starting at `archive` made this block require archive's layers from latest's prelude).
  local book = require("env").book
  local page = tostring(sceneName):match("([^.]+)$")
  print("[spike] prelude sceneName=" .. tostring(sceneName) .. " page=" .. tostring(page))
  local base, prefix = system.ApplicationSupportDirectory, "journeys/2026-12-01/"
  local web = require("App." .. book .. ".components." .. page .. ".layers.web_placeholder_web")
  web.properties.isLocal, web.properties.url = true, "journey.html"
  web.properties.baseDir, web.properties.dirPrefix = base, prefix
  local video = require("App." .. book .. ".components." .. page .. ".layers.video_placeholder_video")
  video.properties.isLocal, video.properties.url = true, "journey.mp4"
  video.properties.baseDir, video.properties.dirPrefix = base, prefix
  print("[spike] S-0.3 bound web/video -> " .. prefix)
end
--
local scene = require('controller.scene').new(sceneName, {
    components = {
      layers = { { bg={} }, { video_placeholder = { class= { "video" } } }, { web_placeholder = { class= { "web" } } } },
      audios = { },
      groups = { },
      timers = { },
      variables = { },
      page = { }
    },
    commands = { },
    onInit = function(scene) print("onInit") end
})
--
return scene
