-- THROWAWAY phase-0 spike harness. Not part of the Journey Store; delete before the
-- implementation modules land. See docs/JOURNEY-STORE-PLAN.md phase 0.
--
-- SPIKE_MODE picks what one run proves:
--   "fixture" -> S-0.1a only: the 1.6 MB baseline page + red banner, full page area
--   "jsvideo" -> S-0.1b (JS under file://) + S-0.2 (native video) side by side
--   "videoplace" -> issue #2: does the page's own `video` layer land where it is told, and does a
--                    native.newVideo created in the same frame land somewhere else? Three surfaces
--                    at known coords (page slot, web control, native video control).
--   "webvideo"  -> issue #2 candidate: the same MP4 inside a native WebView <video>, at the plate.
--
-- The page area in this skin is content x 240..720, y 133..503 (measured from a screenshot:
-- the Simulator window is 960x590 of content with the page plate centred in it).

local M = {}

local SPIKE_MODE = "off"

local TAG = "[spike]"
local AppSupport = system.ApplicationSupportDirectory

-- page plate in content coordinates
local PX, PY, PW, PH = 240, 133, 480, 370

local web_fixture, web_js, video
local videos = {}

local function log(fmt, ...)
  print(TAG, string.format(fmt, ...))
end

local function probePath(p)
  local path = system.pathForFile(p, AppSupport)
  if not path then
    log("probe %s -> MISSING (pathForFile nil)", p)
    return
  end
  local f = io.open(path, "rb")
  if not f then
    log("probe %s -> MISSING (io.open nil) at %s", p, path)
    return
  end
  local size = f:seek("end")
  f:close()
  log("probe %s -> FOUND %d bytes", p, size)
end

local function newWeb(x, y, w, h, tag)
  local wv = native.newWebView(x, y, w, h)
  wv:addEventListener("urlRequest", function(e) log("%s urlRequest %s", tag, tostring(e.url)) end)
  wv:addEventListener("loaded", function(e) log("%s loaded %s", tag, tostring(e.url)) end)
  wv:addEventListener("failed", function(e) log("%s failed %s", tag, tostring(e.error)) end)
  return wv
end

function M:didShow(UI)
  if SPIKE_MODE == "off" then return end
  log("mode=%s didShow content=%.0fx%.0f actual=%.0fx%.0f", SPIKE_MODE,
    display.contentWidth, display.contentHeight,
    display.actualContentWidth, display.actualContentHeight)

  probePath("journeys/2026-12-01/journey.html")
  probePath("journeys/2026-12-01/journey.mp4")
  probePath("spikes/jsprobe.html")

  -- native.newWebView places by its CENTRE in this build (see
  -- lua_modules/kwiksher/kwik/components/kwik/layer_web.lua), native.newVideo by its origin.
  local function webAt(cx, cy, w, h, tag)
    local wv = newWeb(cx, cy, w, h, tag)
    log("%s created centre %.0f,%.0f size %.0fx%.0f", tag, cx, cy, w, h)
    return wv
  end

  ------------------------------------------------------------------ S-0.4 iap on Simulator
  if SPIKE_MODE:match("^iap_") then
    local iap = require("iap_badger")
    local PRODUCT, ITEM = "journey_archive", "unlock_journey_archive"
    local FILENAME = "journey_store.txt"
    local SALT = "phase0-spike-salt" -- throwaway; a shipping salt changes per build

    -- Where does the library actually put it? It defaults to system.DocumentsDirectory and its
    -- ValidLocations table has no ApplicationSupport entry, so this is a measurement, not a guess.
    local function inventoryFile(tag)
      for _, loc in ipairs({ { "Documents", system.DocumentsDirectory },
                             { "ApplicationSupport", system.ApplicationSupportDirectory },
                             { "Caches", system.CachesDirectory } }) do
        local path = system.pathForFile(FILENAME, loc[2])
        local f = path and io.open(path, "r")
        if f then
          local body = f:read("*a") or ""
          f:close()
          log("%s %s/%s PRESENT %d bytes: %s", tag, loc[1], FILENAME, #body,
            (body:gsub("%s+", " "):sub(1, 60)))
        else
          log("%s %s/%s absent", tag, loc[1], FILENAME)
        end
      end
    end

    iap.init{
      catalogue = {
        products = {
          [PRODUCT] = {
            productNames = { apple = "com.kwiksher.kwik5.journey.archive",
                             google = "com.kwiksher.kwik5.journey.archive",
                             amazon = "com.kwiksher.kwik5.journey.archive" },
            productType = "non-consumable",
            onPurchase = function() log("onPurchase fires") iap.setInventoryValue(ITEM, true) end,
            onRefund = function() log("onRefund fires") iap.removeFromInventory(ITEM, true) end,
            simulatorTitle = "Journey Archive",
            simulatorDescription = "Unlock every past journey.",
            simulatorPrice = "$9.99",
          },
        },
        inventoryItems = { [ITEM] = { productType = "non-consumable", reportMissingAsZero = true } },
      },
      filename = FILENAME,
      salt = SALT,
      debugMode = (system.getInfo("environment") == "simulator"),
      verboseDebugOutput = true,
      badHashResponse = function() log("badHashResponse: inventory emptied") end,
      failedListener = function(p, tx) log("failedListener %s", tostring(p)) end,
      cancelledListener = function(p, tx) log("cancelledListener %s", tostring(p)) end,
      handleInvalidProductIDs = true,
      googleConvertOwnedPurchaseEvents = true,
      doNotLoadInventory = (SPIKE_MODE == "iap_restore"),
    }

    log("S-0.4 env=%s targetAppStore=%s debugMode=%s", tostring(system.getInfo("environment")),
      tostring(system.getInfo("targetAppStore")), tostring(system.getInfo("environment") == "simulator"))
    log("S-0.4 after init value=%s", tostring(iap.getInventoryValue(ITEM)))
    inventoryFile("after init")

    iap.loadProducts(function(event, products)
      for key, p in pairs(products or {}) do
        log("S-0.4 loadProducts %s title=%s localizedPrice=%s type=%s", tostring(key),
          tostring(p.title), tostring(p.localizedPrice), tostring(p.type))
      end
    end)

    if SPIKE_MODE == "iap_buy" then
      log("S-0.4 purchasing %s", PRODUCT)
      iap.purchase(PRODUCT, function(product, tx)
        log("S-0.4 purchase callback product=%s value=%s", tostring(product),
          tostring(iap.getInventoryValue(ITEM)))
        -- the library never saves by itself: saveInventory() is public but has no internal caller
        iap.saveInventory()
        log("S-0.4 saveInventory() called")
        inventoryFile("after purchase")
      end)
    elseif SPIKE_MODE == "iap_relaunch" then
      log("S-0.4 relaunch value=%s (must be true)", tostring(iap.getInventoryValue(ITEM)))
    elseif SPIKE_MODE == "iap_restore" then
      log("S-0.4 restore from empty inventory: before=%s", tostring(iap.getInventoryValue(ITEM)))
      local done = false
      iap.restore(false, function(product, event)
        log("S-0.4 restore callback product=%s first=%s value=%s", tostring(product),
          tostring(event and event.firstRestoreCallback), tostring(iap.getInventoryValue(ITEM)))
        if event and event.firstRestoreCallback then
          timer.performWithDelay(500, function()
            log("S-0.4 after restore value=%s", tostring(iap.getInventoryValue(ITEM)))
            iap.saveInventory()
            inventoryFile("after restore")
          end)
        end
      end)
    end
    return
  end

  -- ---------------------------------------- issue #2: video placement, measured in one frame
  if SPIKE_MODE == "videoplace" or SPIKE_MODE == "webvideo" then
    if UI.page ~= "latest" then
      log("%s page=%s — waits for the latest page", SPIKE_MODE, tostring(UI.page))
      return
    end
    timer.performWithDelay(2500, function()
      log("%s content=%.0fx%.0f actual=%.0fx%.0f screenOrigin=%.0f,%.0f scale=%.3f", SPIKE_MODE,
        display.contentWidth, display.contentHeight,
        display.actualContentWidth or -1, display.actualContentHeight or -1,
        display.screenOriginX or 0, display.screenOriginY or 0, display.contentScaleX or 1)

      local pageVideo = require("App.journey.components.latest.layers.video_placeholder_video").obj
      if pageVideo then
        log("page layer video obj x=%s y=%s w=%s h=%s currentTime=%s",
          tostring(pageVideo.x), tostring(pageVideo.y), tostring(pageVideo.width),
          tostring(pageVideo.height), tostring(pageVideo.currentTime))
        local ok, b = pcall(function() return pageVideo.contentBounds end)
        if ok and b then
          log("page layer video contentBounds xMin=%.0f yMin=%.0f xMax=%.0f yMax=%.0f",
            b.xMin, b.yMin, b.xMax, b.yMax)
        else
          log("page layer video contentBounds unavailable (%s)", tostring(b))
        end
      else
        log("page layer video: no obj — the class created nothing")
      end

      if SPIKE_MODE == "webvideo" then
        -- candidate: the plate, with the movie inside a WebView that is known to honour geometry
        if pageVideo then pcall(function() pageVideo.isVisible = false end) end
        local j = require("custom.journey.ui")
        local px, py, pw, ph = j.plate()
        local wv = newWeb(px + pw * 0.5, py + ph * 0.5, pw, ph, "webvideo")
        log("webvideo webview at centre %.0f,%.0f size %.0fx%.0f", px + pw * 0.5,
          py + ph * 0.5, pw, ph)
        local ok, err = pcall(function() wv:request("spikes/video_web.html", AppSupport) end)
        log("webvideo request ok=%s err=%s", tostring(ok), tostring(err))
        web_js = wv
        return
      end

      -- Three native videos, same build, same frame, three insertions. The page's own layer (above)
      -- is created by layer_video, which calls sceneGroup:insert(obj); the viewer's is created loose
      -- and lands at the window origin (§19). This tells us which of those two facts is load-bearing.
      if pageVideo then pcall(function() pageVideo.isVisible = false end) end
      local rects = {
        { "loose",       10, 10, 100, 60, "none" },
        { "afterResize", 120, 10, 100, 60, "resize" },
        { "afterTranslate", 230, 10, 100, 60, "translate" },
      }
      local made = {}
      for i = 1, #rects do
        local r = rects[i]
        local v = native.newVideo(r[2], r[3], r[4], r[5])
        pcall(function() v:load("journeys/2026-01-01/journey.mp4", AppSupport) end)
        pcall(function() v:play() end)
        if r[6] == "resize" then
          local ok, err = pcall(function() v:resize(r[4], r[5]) end)
          log("afterResize resize(%d,%d) ok=%s err=%s", r[4], r[5], tostring(ok), tostring(err))
        elseif r[6] == "translate" then
          local ok, err = pcall(function() v:translate(r[2], r[3]) end)
          log("afterTranslate translate(%d,%d) ok=%s err=%s", r[2], r[3], tostring(ok), tostring(err))
        end
        made[i] = v
        local ok, b = pcall(function() return v.contentBounds end)
        log("variant=%s asked %d,%d %dx%d readback x=%s y=%s w=%s h=%s bounds=%s", r[1],
          r[2], r[3], r[4], r[5], tostring(v.x), tostring(v.y), tostring(v.width),
          tostring(v.height), ok and b and string.format("%.0f,%.0f..%.0f,%.0f", b.xMin, b.yMin,
            b.xMax, b.yMax) or tostring(b))
      end
      videos = made
    end)
    return
  end

  -- ---------------------------------------- hiding a native view: move, isVisible, assignment
  if SPIKE_MODE == "hide" then
    if UI.page ~= "latest" then log("hide: page=%s waits for latest", tostring(UI.page)) return end
    timer.performWithDelay(2000, function()
      local pageVideo = require("App.journey.components.latest.layers.video_placeholder_video").obj
      if pageVideo then pcall(function() pageVideo.isVisible = false end) end
      local W = display.actualContentWidth or display.contentWidth
      local H = display.actualContentHeight or display.contentHeight
      local v = native.newVideo(W * 0.5, H * 0.35, 300, 169)
      pcall(function() v:load("journeys/2026-01-01/journey.mp4", AppSupport) end)
      pcall(function() v:play() end)
      videos = { v }
      log("hide t=0 created at %.0f,%.0f 300x169 (readback x=%s y=%s)", W * 0.5, H * 0.35,
        tostring(v.x), tostring(v.y))

      timer.performWithDelay(2000, function()
        local ok, err = pcall(function() v:translate(0, 600) end)
        log("hide t=2 translate(0,600) ok=%s err=%s readback x=%s y=%s", tostring(ok),
          tostring(err), tostring(v.x), tostring(v.y))
      end)
      timer.performWithDelay(4000, function()
        pcall(function() v:translate(0, -600) end)
        log("hide t=4 translate(0,-600) back, readback x=%s y=%s", tostring(v.x), tostring(v.y))
        v.isVisible = false
        log("hide t=4 isVisible=false")
      end)
      timer.performWithDelay(6000, function()
        v.isVisible = true
        log("hide t=6 isVisible=true")
        local ok, err = pcall(function() v.x = 60 v.y = 60 end)
        log("hide t=6 direct x=60 y=60 ok=%s err=%s readback x=%s y=%s", tostring(ok),
          tostring(err), tostring(v.x), tostring(v.y))
      end)
    end)
    return
  end

  if SPIKE_MODE == "download" then
    local journey = require("custom.journey")
    timer.performWithDelay(2500, function()
      local index = journey.index()
      local latest = index and require("custom.journey.catalog").latestId(index)
      if not latest then log("S-3 no catalog yet") return end
      local record = index.downloads[latest]
      if record and record.status == "complete" then
        log("S-3 latest=%s already complete", latest)
        return
      end
      log("S-3 downloading latest=%s from status=%s", latest, tostring(record and record.status))
      local ok, err = journey.download(latest, function(done, note, rec)
        log("S-3 download id=%s ok=%s note=%s status=%s", latest, tostring(done),
          tostring(note), tostring(rec and rec.status))
      end)
      if not ok then log("S-3 refused: %s", tostring(err)) end
    end)
    return
  end

  if SPIKE_MODE == "layers" and UI.page ~= "latest" then
    log("S-0.3 page=%s builds with native_dir installed; props.systemDir=%s imgDir=%s", tostring(UI.page),
      tostring((require("controller.Application").get().props.systemDir)),
      tostring((require("controller.Application").get().props.imgDir)))
    return
  end

  if SPIKE_MODE == "layers" then
    -- S-0.3: the page's own layer classes do the work; just report what exists afterwards.
    local app = require("controller.Application").get()
    log("S-0.3 props.systemDir=%s wwwDir=%s assetDir=%s turnOffNativeVideo=%s",
      tostring(app.props.systemDir), tostring(app.props.wwwDir), tostring(app.props.assetDir),
      tostring(app.props.turnOffNativeVideo))
    timer.performWithDelay(1500, function()
      local web = require("App.journey.components.latest.layers.web_placeholder_web")
      local video = require("App.journey.components.latest.layers.video_placeholder_video")
      log("S-0.3 web.obj=%s video.obj=%s video.currentTime=%s video.totalTime=%s",
        tostring(web.obj ~= nil), tostring(video.obj ~= nil),
        tostring(video.obj and video.obj.currentTime), tostring(video.obj and video.obj.totalTime))
      for _, entry in ipairs({ { "video", video.obj }, { "web", web.obj } }) do
        local o = entry[2]
        if o then
          log("S-0.3 %s geometry x=%s y=%s w=%s h=%s visible=%s", entry[1], tostring(o.x),
            tostring(o.y), tostring(o.width), tostring(o.height), tostring(o.isVisible))
        else
          log("S-0.3 %s has no object", entry[1])
        end
      end
    end)
    return
  end

  if SPIKE_MODE == "fixture" then
    -- ------------------------------------------------------- S-0.1a: real page, full plate
    web_fixture = webAt(480, 300, 460, 330, "S-0.1a")
    local ok, err = pcall(function()
      web_fixture:request("journeys/2026-12-01/journey.html", AppSupport)
    end)
    log("S-0.1a request ok=%s err=%s", tostring(ok), tostring(err))
    return
  end

  -- ------------------------------------------------------- S-0.1b: does page JS run at all?
  web_js = webAt(480, 225, 460, 170, "S-0.1b")
  local okB, errB = pcall(function()
    web_js:request("spikes/jsprobe.html", AppSupport)
  end)
  log("S-0.1b request ok=%s err=%s", tostring(okB), tostring(errB))

  -- --------------------------------------------------------------------- S-0.2 native video
  video = native.newVideo(250, 320, 460, 160)
  log("S-0.2 created origin 250,320 size 460x160")
  video:addEventListener("ready", function(e) log("S-0.2 ready %s", tostring(e.name)) end)
  video:addEventListener("play", function(e) log("S-0.2 event play") end)
  video:addEventListener("ended", function(e) log("S-0.2 ended") end)

  local okV, errV = pcall(function()
    video:load("journeys/2026-12-01/journey.mp4", AppSupport)
  end)
  log("S-0.2 load ok=%s err=%s", tostring(okV), tostring(errV))

  timer.performWithDelay(600, function()
    local okP, errP = pcall(function() video:play() end)
    log("S-0.2 play ok=%s err=%s isPlaying=%s currentTime=%s totalTime=%s",
      tostring(okP), tostring(errP), tostring(video.isPlaying),
      tostring(video.currentTime), tostring(video.totalTime))
  end)

  for i = 1, 3 do
    timer.performWithDelay(600 + i * 1000, function()
      log("S-0.2 sample %d currentTime=%s isPlaying=%s", i,
        tostring(video and video.currentTime), tostring(video and video.isPlaying))
    end)
  end
end

function M:didHide() end
function M:destroy()
  if web_fixture then web_fixture:removeSelf() web_fixture = nil end
  if web_js then web_js:removeSelf() web_js = nil end
  if video then video:removeSelf() video = nil end
  for i = 1, #videos do pcall(function() videos[i]:removeSelf() end) end
  videos = {}
end

return M
