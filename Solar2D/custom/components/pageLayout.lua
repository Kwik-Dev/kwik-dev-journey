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
  for _, name in ipairs({ "video_placeholder", "web_placeholder" }) do
    local x, y, w, h = slotRect(name)
    local obj = sceneGroup[name]
    if x and obj then
      obj.x, obj.y = x, y
      obj.width, obj.height = w, h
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
  local armed = fullscreen.arm(UI, {
    layers   = { "video_placeholder", "web_placeholder" },
    hide     = { "bg" },
    hotspots = {
      { name = "video_placeholder", label = "FULL" },
      { name = "web_placeholder",   label = "FULL" },
    },
  })
  print("[pageLayout] fullscreen armed on " .. tostring(armed) .. " layer(s)")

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
    Runtime:addEventListener("orientation", function(event)
      -- an upside-down device is not a layout this book has; keep the portrait
      -- arrangement rather than re-deriving one
      layoutSlots(UI)
      timer.performWithDelay(60, function()
        layoutSlots(UI)
        local fullscreen = require("custom.fullscreen")
        if fullscreen.layout then
          fullscreen.layout()
        end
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
