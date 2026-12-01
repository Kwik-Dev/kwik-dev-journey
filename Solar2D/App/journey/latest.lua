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
