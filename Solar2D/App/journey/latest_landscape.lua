local sceneName = ...
--
-- Required, and required *here*: the `video` / `web` class modules have to be
-- patched after `newModule` exists but before the scene instantiates them, so the
-- movie and web view hand their objects over. Everything else about this page
-- lives in custom/components/pageLayout.lua.
-- `latest_landscape` is a first-class page, not a mode: it carries its own authored layerProps
-- (two columns, fixed geometry), so the store never re-places its slots. Everything else — binding,
-- the FULL chips, the chrome — is shared with `latest` through custom/.
local pageName = tostring(sceneName):match("([^.]+)$")
require("custom.fullscreen").publish(require("env").book, pageName, {
  video_placeholder = "video",
  web_placeholder   = "web",
})
--
-- T-4.2: bind the two native layers to the journey this page should show — a downloaded one from
-- Application Support when there is one, the embedded baseline otherwise (design §6.4). The page is
-- the scene name's last segment, NOT `env.page`: that is only the boot page, and reading it here
-- made this prelude require `archive`'s layer modules when the app started on `archive`
-- (KNOWN-ISSUES §14).
require("custom.journey.layers").bind(require("env").book, pageName)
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
