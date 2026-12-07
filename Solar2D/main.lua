local env = require("env")
env.book   = "journey"
env.page = "latest"
env.lang   = ""
--
env.restore = false
--
-- env.mode = "development"
-- Scripted gate runs only (see journeyLatest.lua / journeyArchive.lua). Uncomment one pair to drive
-- a page transition or a viewer step for a screenshot; never set in a build.
-- These three are commented out at rest: a plain `kwik run .` must boot to `latest` and sit
-- still, or every manual look at the app is a scripted gate run (KNOWN-ISSUES §19).
-- env.journeyAutoHeader = "settings"   -- open the shared header's sheet on latest
-- env.journeyAutoSet = "fixtures"      -- switch set without a tap (header rebind gate)
-- env.journeyAutoNav = "archive"
-- env.journeyAutoLang = "ja"
-- env.journeyAutoArchive = "viewerback"
-- env.journeyAutoDeleteId = "2026-02-01"
-- env.journeyAutoViewerToggle = false
-- env.journeyCapture = "archive.png"   -- save the page itself (no Simulator skin); native views are not captured
env.mode = "production"      -- device-skin runs: no editor chrome (see KNOWN-ISSUES §20c)
-- Where the app gets its catalog and media. One line, and it is the only thing a run changes:
--   "dev"   → http://127.0.0.1:8088/v1      Scripts/journey_dev_server.py (local out/v1 tree)
--   "stage" → journey-api-stage.kwiksher.workers.dev   R2 bucket journey-media-stage
--   "prod"  → journey-api.kwiksher.workers.dev         R2 bucket journey-media (Worker not deployed yet)
-- `dev` needs the dev server running, or every boot logs "network request failed: http://127.0.0.1".
env.target = "stage"         -- …the deployed Worker, so the Simulator reads real Cloudflare media
-- env.mode = "debug" -- need kawik5-plugin src from kwiksher's repo

--
if env.mode == "development" or env.mode == "debug" then
  env.props = {
    name = env.book,
    editor = true,
    gotoPage = env.page,
    language = env.lang, -- empty string "" is for a single language project
    position = {x = 0, y = 0},
    gotoLastBook = false,
    unitTest = false,
    httpServer = true,
    scale      = 1,
    showPageName = true,
    turnOffNativeVideo = false -- PHASE-0 SPIKE S-0.3: was true; the store needs the real movie
  }
elseif env.mode == "production" then
  env.props = {
    name = env.book,
    editor = false,
    gotoPage = env.page,
    language = env.lang, -- empty string "" is for a single language project
    position = {x = 0, y = 0},
    gotoLastBook = false,
    unitTest = false,
    httpServer = false,
    showPageName = false,
    turnOffNativeVideo = false
  }
elseif env.mode == "behaviorTree" then

  require("custom.components.myComponent")

  -- Same nil hazard as every other resource path on Android: `pathForFile("")` is nil in a packed
  -- build, so the entries collapse to relative paths and never match. Only `behaviorTree` mode
  -- reaches this branch, but it is the same bug the Android device build hit in `env.lua`.
  local resourcePath = system.pathForFile("", system.ResourceDirectory) or ""
  local appPath = "/Behavior/" .. env.book
  local kwikPath = "/lua_modules/kwiksher/kwik"
  package.path = resourcePath .. appPath .. "/?.lua;" ..
                 resourcePath .. appPath .. "/?/?.lua;" ..
                 resourcePath .. kwikPath .. "/?.lua;" ..
                 resourcePath .. kwikPath .. "/?/?.lua;" ..
                 package.path

    -- Require Composer for scene management
  local composer = require("composer")

  -- Start with the selected behavior-tree scene
  local sceneModule = "Behavior."..env.book..".views."..env.page.."."..env.page.."Scene"
  local okScene, sceneOrErr = pcall(require, sceneModule)
  if not okScene then
    print("Failed to load scene module:", sceneModule)
    print(sceneOrErr)
    return
  end

  composer.gotoScene(sceneModule)

  --Start automated test after scene loads
  -- timer.performWithDelay(1000, function()
  --     print("\n=== Starting Automated Test (Jump to Choices) ===\n")
  --     local sceneTest = require("tests."..env.page.."SceneTest")
  --     sceneTest.start()
  -- end)
  return
end
--
--
system.setTapDelay(0.2)
--
--
if env.setPlugin(env.mode)  then
  if env.mode == "development" or env.mode == "debug" then
    local forceReloadModules = {
      "kwiksher.kwik.controller.ApplicationUI",
      "kwiksher.kwik.controller.scene",
      "kwiksher.kwik.controller.Application",
      "kwiksher.kwik.components.kwik.layer_image"
    }
    for i = 1, #forceReloadModules do
      package.loaded[forceReloadModules[i]] = nil
    end
  end

  local kwik = require("kwiksher.kwik")
  -- The store boots here: after the plugin is required (components.kwik.*, kwikGlobal.ROOT resolve)
  -- and before kwik.bootstrap, because it installs the layer-class patch the page preludes capture.
  require("custom.journey").boot{ book = env.book, page = env.page }
  --
  --display.setDefault( "background", 0.2, 0.2, 0.2, 0.1 )
  kwik.useGradientBackground()
  --

  if env.restore and  kwik.restore() then
    native.showAlert("kwik", "restored comment it out kwik.restore()")
    return
  end

  kwik.setCustomModule(
    "custom",
    {
      commands = {"myEvent"},
      components = {
        -- "align",
        "myComponent",
        "pageLayout",
        "thumbnailNavigation",
        "journeyLatest",
        "journeyArchive",
        "journeySpike", -- THROWAWAY phase-0 spike harness, remove with custom/components/journeySpike.lua
        "index"
        -- "keyboardNavigation",
      }
    }
  )
  --
  kwik.bootstrap(env.props)
  --
end

