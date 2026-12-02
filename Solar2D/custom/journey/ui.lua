-- custom/journey/ui.lua — the handful of measurements and widgets both store components need.
--
-- The page plate is 480 wide and sits centred; the native `web`/`video` views and the chips all
-- have to agree on that rect, and the bottom 34 px strip is the only place a tap reaches a Corona
-- object when a native view is on screen (KNOWN-ISSUES §5).

local M = {}

M.PLATE_W = 480
M.STRIP = 34

function M.plate()
  local width, height = display.contentWidth, display.contentHeight
  local plateW = math.min(M.PLATE_W, width - 40)
  local plateH = math.min(370, height - M.STRIP - 40)
  local x = (width - plateW) * 0.5
  local y = (height - plateH) * 0.5 - 10
  return x, y, plateW, plateH
end

function M.group(parent)
  local group = display.newGroup()
  if parent then parent:insert(group) end
  return group
end

--- A chip: a filled rect with a label, tap on the rect (not on a native view), returns the group.
function M.chip(options)
  local group = display.newGroup()
  local width = options.width or 84
  local height = options.height or 22
  local background = display.newRoundedRect(group, 0, 0, width, height, 6)
  background.x, background.y = options.x, options.y
  background:setFillColor(options.fill and options.fill[1] or 0.12,
    options.fill and options.fill[2] or 0.12,
    options.fill and options.fill[3] or 0.14,
    options.fill and options.fill[4] or 0.92)
  local label = display.newText{
    parent = group, text = options.label or "", x = options.x, y = options.y,
    font = native.systemFontBold, fontSize = options.fontSize or 11,
  }
  label:setFillColor(1, 1, 1)
  if options.onTap then
    background:addEventListener("tap", function() options.onTap() end)
    background.isHitTestable = true
  end
  group.chip = background
  group.label = label
  return group
end

--- A small state badge ("LOCKED", "OPEN", "42%"…), drawn to the left of a card's title.
function M.badge(parent, x, y, text, colour)
  local label = display.newText{
    parent = parent, text = text, x = x, y = y,
    font = native.systemFontBold, fontSize = 10,
  }
  label.anchorX = 0
  label:setFillColor(colour and colour[1] or 0.35, colour and colour[2] or 0.35,
    colour and colour[3] or 0.38)
  return label
end

return M
