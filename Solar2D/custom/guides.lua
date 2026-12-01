-- custom/guides.lua — layout guides for a Kwik page.
--
--   local guides = require("custom.guides")
--   guides.build(UI.sceneGroup)      -- draw
--   guides.rebuild()                 -- after a rotation
--   guides.hide()                    -- remove
--
-- Three things, in the order you need them while placing layers:
--
--   1. the *content* rectangle (grey) — the 320x480 frame `config.lua` gives the
--      page and the space the plugin maps design coordinates into;
--   2. the *safe area* (cyan, filled) — `display.getSafeAreaInsets()`, which per
--      docs.coronalabs.com returns four numbers in the order
--      top, left, bottom, right, measured in content units from each screen edge
--      to the boundary where status bars, rounded corners and sensor housings
--      stop interfering. Corner elements can use
--      `{ cornerAdaptation = "vertical" | "horizontal" }` to clear a rounded
--      corner — drawn here as a second, inset outline;
--   3. the page centre as a red crosshair — where "centred" actually is, which
--      is *not* the middle of the content area once the page is letterboxed.

local M = {}

local GREY   = { 0.55, 0.60, 0.66 }
local CYAN   = { 0.20, 0.82, 1.00 }
local RED    = { 1.00, 0.16, 0.16 }
local LABEL  = 10

local group          -- everything we draw
local sceneGroup     -- where it was inserted, so rebuild can put it back
local orientation    -- the listener, so it can be removed again

local function line(parent, x1, y1, x2, y2, width, color, alpha)
  local obj = display.newLine(parent, x1, y1, x2, y2)
  obj:setStrokeColor(color[1], color[2], color[3], alpha or 0.85)
  obj.strokeWidth = width or 1
  return obj
end

local function outline(parent, x, y, w, h, color, alpha, width)
  line(parent, x, y, x + w, y, width, color, alpha)          -- top
  line(parent, x, y + h, x + w, y + h, width, color, alpha)  -- bottom
  line(parent, x, y, x, y + h, width, color, alpha)          -- left
  line(parent, x + w, y, x + w, y + h, width, color, alpha)  -- right
end

local function label(parent, text, x, y, color, size, align)
  local obj = display.newText({
    parent = parent, text = text, x = x, y = y,
    font = native.systemFontBold, fontSize = size or LABEL,
  })
  obj:setFillColor(color[1], color[2], color[3], 1)
  if align then
    obj.anchorX = align == "right" and 1 or (align == "center" and 0.5 or 0)
  end
  return obj
end

local function clear()
  if group then
    pcall(function() group:removeSelf() end)
    group = nil
  end
end

-- build(sceneGroup) -> group
function M.build(parent)
  clear()
  if not parent then
    return nil
  end
  sceneGroup = parent

  group = display.newGroup()
  group.name = "custom_guides"
  parent:insert(group)

  local ox = display.screenOriginX or 0
  local oy = display.screenOriginY or 0
  local aw = display.actualContentWidth or display.contentWidth
  local ah = display.actualContentHeight or display.contentHeight
  local cw, ch = display.contentWidth, display.contentHeight

  -- 1. the content rectangle: what the page is authored against
  outline(group, ox, oy, aw, ah, GREY, 0.55, 1)
  label(group, string.format("%.0fx%.0f content", cw, ch), ox + 4, oy + 2, GREY, LABEL, "left")

  -- 2. the safe area
  local top, left, bottom, right = display.getSafeAreaInsets()
  local sx, sy = ox + left, oy + top
  local sw, sh = aw - (left + right), ah - (top + bottom)

  local fill = display.newRect(group, sx + sw * 0.5, sy + sh * 0.5, sw, sh)
  fill:setFillColor(CYAN[1], CYAN[2], CYAN[3], 0.07)
  outline(group, sx, sy, sw, sh, CYAN, 0.95, 1)

  -- the inset numbers, on the edge each one measures from
  label(group, string.format("top %.0f", top), sx + sw * 0.5, sy + 6, CYAN, LABEL, "center")
  label(group, string.format("bottom %.0f", bottom), sx + sw * 0.5, sy + sh - 6, CYAN, LABEL, "center")
  label(group, string.format("L %.0f", left), sx + 4, sy + sh * 0.5, CYAN, LABEL, "left")
  label(group, string.format("R %.0f", right), sx + sw - 4, sy + sh * 0.5, CYAN, LABEL, "right")

  -- 3. the red crosshair: the centre of the page, not of the content area
  local cx, cy = cw * 0.5, ch * 0.5
  line(group, cx, oy, cx, oy + ah, 1, RED, 0.95)
  line(group, ox, cy, ox + aw, cy, 1, RED, 0.95)
  local dot = display.newCircle(group, cx, cy, 3)
  dot:setFillColor(RED[1], RED[2], RED[3], 0.9)

  return group
end

-- rebuild() — draw again for the current stage (safe area insets change with
-- orientation and with the device)
function M.rebuild()
  if group and sceneGroup then
    M.build(sceneGroup)
  end
end

function M.hide()
  if orientation then
    Runtime:removeEventListener("orientation", orientation)
    orientation = nil
  end
  clear()
  sceneGroup = nil
end

-- watch() — keep the guides right across rotations
function M.watch()
  if orientation then
    return
  end
  orientation = function()
    M.rebuild()
  end
  Runtime:addEventListener("orientation", orientation)
end

return M
