-- custom/components/pageLayout.lua — page layout for the `journey` book, run as a
-- Kwik custom component instead of being written into the generated page file.
--
-- Registered in Solar2D/main.lua:
--
--   kwik.setCustomModule("custom", {
--     components = { "myComponent", "pageLayout", … }
--   })
--
-- Two things happen here, and the split matters:
--
--   * at *module load* — before any scene exists — the `video` / `web` class
--     modules are patched so they hand over the object they build (the plate
--     under a layer's name is not the movie or the web view). A component hook
--     cannot do this: `create` runs after the scene has already instantiated the
--     classes.
--   * at `didShow` — after the layers exist — the layout guides are drawn and the
--     two slots are placed from the same rect the FULL chips use, then kept right
--     across rotations.

local env = require("env")

-- NOTE: `publish` cannot live here. Requiring a page's layer class this early —
-- the component module is loaded during bootstrap, before the scene machinery
-- defines `newModule` — leaves it in an errored state and the scene then fails
-- with "loop or previous error loading module". It stays as the short prelude at
-- the top of the page file, which runs after `newModule` exists and before
-- `controller.scene.new` instantiates the classes.

local M = {}

local debugUI = (env.mode == "development" or env.mode == "debug")
local wired = false   -- the orientation listener is installed once per session
local lastOrientation = nil

-- slotRect(name) -> x, y, w, h
--
-- The plugin's own mapping of a layer's authored rect (`app.getPosition`:
-- design * 0.25, with the 480x320 page centred in the content). The FULL chips in
-- custom/fullscreen.lua are placed from the same numbers, so a plate and its chip
-- cannot disagree.
local function slotRect(name)
  local ok, props = pcall(function()
    return require("App." .. env.book .. ".components." .. env.page
      .. ".layers." .. name).layerProps
  end)
  if not ok or type(props) ~= "table" or not (props.x and props.y and props.width) then
    return nil
  end
  local ox = (display.contentWidth - 480) * 0.5
  local oy = (display.contentHeight - 320) * 0.5
  return props.x * 0.25 + ox,
         props.y * 0.25 + oy,
         props.width * (props.xScale or 1),
         props.height * (props.yScale or 1)
end

local function layoutSlots(UI)
  local sceneGroup = UI and UI.sceneGroup
  if not sceneGroup then
    return
  end
  -- the slot centres come from the store, which also sizes them through `layerProps` (a native view
  -- cannot be resized after create), so the plate, the caption and the view agree by construction;
  -- the plugin's own `slotRect` stays as the fallback for a page the store does not own
  local okRects, rects = pcall(function()
    local layers = require("custom.journey.layers")
    return layers.currentRects(env.book, UI.page or env.page)
  end)
  for _, name in ipairs({ "video_placeholder", "web_placeholder" }) do
    local key = name:match("^(%a+)") -- video / web
    local rect = okRects and rects and rects[key] or nil
    local x, y, w, h = slotRect(name)
    local obj = sceneGroup[name]
    if obj and (rect or x) then
      -- Native views ignore the scene group's transform (they are drawn above the whole scene in
      -- window coordinates), so after a rotation — where the group is re-centred and scaled — a
      -- rect expressed in content coordinates lands somewhere else than the Corona caption drawn
      -- beside it. Ask the group where our point actually ends up on screen, and scale the size by
      -- the group's scale, so the view and its caption cannot disagree.
      local nx, ny = rect and rect.cx or x, rect and rect.cy or y
      local sx, sy = 1, 1
      if sceneGroup and sceneGroup.localToContent then
        local ok, tx, ty = pcall(function() return sceneGroup:localToContent(nx, ny) end)
        if ok and tx then nx, ny = tx, ty end
        sx, sy = sceneGroup.xScale or 1, sceneGroup.yScale or 1
        if sx == 0 then sx = 1 end
        if sy == 0 then sy = 1 end
      end
      obj.x, obj.y = nx, ny
      if rect then obj.width, obj.height = rect.w * sx, rect.h * sy end
      print(string.format(
        "[pageLayout] slot %s -> %.1f,%.1f %.0fx%.0f (asked %.1f,%.1f %.0fx%.0f) content %.0fx%.0f",
        name, obj.x or -1, obj.y or -1, obj.width or -1, obj.height or -1,
        rect and rect.cx or x or -1, rect and rect.cy or y or -1,
        rect and rect.w or w or -1, rect and rect.h or h or -1,
        display.actualContentWidth or -1, display.actualContentHeight or -1))
    end
  end
  local bg = sceneGroup["bg"]
  if bg then
    bg.x, bg.y = display.contentWidth * 0.5, display.contentHeight * 0.5
  end
end

function M:init(UI)
end

function M:create(UI)
end

-- didShow runs after the layers exist; `onInit` in the page file does not
function M:didShow(UI)
  layoutSlots(UI)

  -- the FULL chips beside each slot (the tap on a native view never reaches the
  -- scene, so the chips are what actually receives it)
  local fullscreen = require("custom.fullscreen")
  -- an HTML-only journey has no movie slot (layers.slotRects() drops it), so it gets no FULL chip
  -- for a surface that does not exist
  local okRects, rects = pcall(function()
    return require("custom.journey.layers").currentRects(env.book, UI.page or env.page)
  end)
  local hasVideo = not (okRects and rects and rects.video == nil)
  local layersArmed = hasVideo and { "video_placeholder", "web_placeholder" } or { "web_placeholder" }
  local hotspots = hasVideo
    and { { name = "video_placeholder", label = "FULL", icon = "video" },
          { name = "web_placeholder", label = "FULL", icon = "web" } }
    or { { name = "web_placeholder", label = "FULL", icon = "web" } }
  local armed = fullscreen.arm(UI, {
    layers   = layersArmed,
    hide     = { "bg" },
    hotspots = hotspots,
  })
  if not hasVideo then
    -- the placeholder plate is still in the scene (exporter output); keep it out of the way
    local scene = UI and UI.sceneGroup
    if scene and scene["video_placeholder"] then scene["video_placeholder"].isVisible = false end
  end
  print("[pageLayout] fullscreen armed on " .. tostring(armed) .. " layer(s)")
  -- arm() lays the surfaces out from the plugin's own rect while it builds the chips, so the
  -- store's placement has to be re-applied after it — otherwise the view sits at the plugin's
  -- position and the caption sits at ours. The chips move onto their own caption lines for the same
  -- reason: a chip 12 px under a slot lands on the next slot's caption once the slots are 147 tall.
  layoutSlots(UI)
  local okRects, rects = pcall(function()
    local layers = require("custom.journey.layers")
    return layers.currentRects(env.book, UI.page or env.page)
  end)
  if okRects and rects then
    for key, rect in pairs(rects) do
      local chip = fullscreen.chip(key .. "_placeholder")
      if chip then
        -- the authored landscape page names its chip position (the movie's sits bottom-left);
        -- everything else puts it at the right end of the caption line
        local spot = rect.chip
        chip.x, chip.y = spot and spot.x or (rect.x + rect.w - 33),
          spot and spot.y or (rect.labelY - 8)
      end
    end
  end

  if debugUI then
    local guides = require("custom.guides")
    local ok, err = pcall(function()
      guides.build(UI.sceneGroup)
      guides.watch()
    end)
    print("[pageLayout] guides=" .. tostring(ok) .. " " .. tostring(err))
  end

  if not wired then
    wired = true
    -- A rotation is a page transition, not a re-layout: `native` views and the Corona chrome stop
    -- agreeing about the content area once the stage transform changes, and no amount of re-assigning
    -- x/y fixes that (measured). `latest_landscape` is a page authored at landscape geometry, so the
    -- surfaces are created at the right size in the right place, and `latest` is authored for
    -- portrait. Both directions go through `gotoPage`, which is the one path this book has that
    -- reliably builds a page with its sceneProps.
    Runtime:addEventListener("orientation", function(event)
      local viewer = require("custom.journey.viewer")
      if viewer.isOpen() then
        viewer.onOrientation()          -- the viewer owns its own surface
        return
      end
      -- the listener is installed once, on whichever page was first shown, so the page has to come
      -- from the app's current scene — `UI` here is that first page's UI and says "latest" forever
      local app = require("controller.Application").get()
      local current = app and app.scene and app.scene.UI and app.scene.UI.page
      local page = current or UI.page or env.page
      local target = nil
      if page == "latest" and event.type:match("^landscape") then
        target = "latest_landscape"
      elseif page == "latest_landscape" and event.type:match("^portrait") then
        target = "latest"
      end
      if not target or lastOrientation == event.type then return end
      lastOrientation = event.type
      timer.performWithDelay(150, function()
        local ok, err = pcall(function()
          require("kwiksher.kwik.commands.kwik.pageAction"):gotoPage(target, "fade", 0, 0.2)
        end)
        print("[pageLayout] orientation " .. tostring(event.type) .. " -> " .. target
          .. " ok=" .. tostring(ok) .. " " .. tostring(err))
      end)
    end)
  end
end

function M:didHide(UI)
end

function M:destroy(UI)
end

--
return M
