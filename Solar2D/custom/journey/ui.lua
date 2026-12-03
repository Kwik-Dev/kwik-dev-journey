-- custom/journey/ui.lua — the handful of measurements and widgets both store components need.
--
-- The page plate is 480 wide and sits centred; the native `web`/`video` views and the chips all
-- have to agree on that rect, and the bottom 34 px strip is the only place a tap reaches a Corona
-- object when a native view is on screen (KNOWN-ISSUES §5).

local M = {}

M.PLATE_W = 480
M.STRIP = 34

--- The store draws into the whole content area, not into a measured plate.
---
--- The first version hardcoded the Kwik editor skin's 480x370 plate, which was wrong the moment the
--- app ran in a device skin (iPhone 6, 750x1334): the chips landed mid-screen and the footer was
--- clipped. `actualContent*` is the area the app actually owns on whatever skin is selected, and
--- the bottom `M.STRIP` stays free because a native view covering it would eat the taps
--- (KNOWN-ISSUES §5).
--- One place that knows the area the store may draw in, so every region derives from the same numbers.
---
--- The SAFE area, not the content area: `actualContent*` describes the whole surface, so on a notched
--- skin its top 44 pt are under the notch — measured on the iPhone 12-class skin as
--- `safe=375x734 at 0,44` versus `actual=375x812 at 0,0` — and the archive's heading was drawn inside
--- it (issue #4). `safeActualContent*` falls back to `actualContent*` on a device with no cutout.
function M.content()
  local w = display.safeActualContentWidth or display.actualContentWidth or display.contentWidth
  local h = display.safeActualContentHeight or display.actualContentHeight or display.contentHeight
  local ox = display.safeScreenOriginX or display.screenOriginX or 0
  local oy = display.safeScreenOriginY or display.screenOriginY or 0
  return ox, oy, w, h
end

function M.margin()
  local _, _, w = M.content()
  return math.max(8, math.floor(w * 0.02))
end

function M.plate()
  local originX, originY, width, height = M.content()
  local margin = M.margin()
  local x = originX + margin
  local y = originY + margin
  local w = width - margin * 2
  local h = height - margin * 2 - M.STRIP
  return x, y, w, h
end

--- The control band: the bottom `STRIP`, inset by the same margin as the plate, so its top edge is
--- the plate's bottom edge and the two regions never overlap or leave a gap (UI reference §2).
function M.strip()
  local originX, originY, width, height = M.content()
  local margin = M.margin()
  return originX + margin, originY + height - margin - M.STRIP, width - margin * 2, M.STRIP
end

--- Every chip on every screen sits on this line, so the row never appears to move.
function M.stripCentreY()
  local _, y, _, h = M.strip()
  return y + h * 0.5
end

--- The viewer's rect: full-bleed content, strip excluded. A movie is content, not a card.
function M.surface()
  local originX, originY, width, height = M.content()
  return originX, originY, width, height - M.margin() - M.STRIP
end

M.BACKDROP = { 0.02, 0.03, 0.04 }

function M.viewport()
  return display.actualContentWidth or display.contentWidth,
    display.actualContentHeight or display.contentHeight,
    display.screenOriginX or 0, display.screenOriginY or 0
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
  -- a light chip needs dark ink: white-on-grey was invisible (the set bar's unselected
  -- abbreviations read as blank in the Simulator)
  local ink = options.labelColour
  label:setFillColor(ink and ink[1] or 1, ink and ink[2] or 1, ink and ink[3] or 1)
  -- the label must never eat the tap meant for the plate underneath it
  label.isHitTestable = false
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
