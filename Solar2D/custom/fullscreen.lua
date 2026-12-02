-- custom/fullscreen.lua — tap-to-fullscreen for a Kwik `web` / `video` layer,
-- with a strip left free at the bottom for the way back.
--
-- Measured on the desktop Simulator, and the reason this module looks the way
-- it does:
--
--   * `web` and `video` are *replacement* classes: the layer becomes a native
--     view outside the scene graph, so it ignores the stage transform and any
--     geometry assigned to it after create. A tap on it never reaches the
--     scene — a click lands in the WKWebView's DOM instead. So the tap lives on
--     a Corona chip beside the slot, and the way out lives in a strip the
--     native view does not cover.
--   * the object under a layer's name is the plate, not the replacement;
--     `publish` patches the class module before the scene builds it so the real
--     object is captured.

local M = {}

local DEFAULT_STRIP = 34
local CHIP_W, CHIP_H = 74, 20

local state = { obj = nil, saved = nil, opts = nil, name = nil, UI = nil, layers = nil, hotspots = nil, baseW = nil, baseH = nil }
local chips = {}      -- layer name -> chip group ("__close" is the strip chip)
local surfaces = {}   -- layer name -> object the class created

local function surface(name, UI)
  if surfaces[name] then
    return surfaces[name]
  end
  return UI and UI.sceneGroup and UI.sceneGroup[name] or nil
end

local function stageRect()
  local w = display.actualContentWidth or display.contentWidth
  local h = display.actualContentHeight or display.contentHeight
  return (display.screenOriginX or 0) + w * 0.5, (display.screenOriginY or 0) + h * 0.5, w, h
end

-- the layer's authored rect, mapped the way the plugin maps it
local function slotRect(name, UI)
  if not (name and UI) then return nil end
  local ok, props = pcall(function()
    return require("App." .. tostring(UI.book) .. ".components." .. tostring(UI.page)
      .. ".layers." .. name).layerProps
  end)
  if not ok or type(props) ~= "table" or not (props.x and props.y and props.width and props.height) then
    return nil
  end
  local ox = (display.contentWidth - 480) * 0.5
  local oy = (display.contentHeight - 320) * 0.5
  return props.x * 0.25 + ox, props.y * 0.25 + oy,
    props.width * (props.xScale or 1), props.height * (props.yScale or 1)
end

local function set(obj, key, v) pcall(function() obj[key] = v end) end

local function isVideo(obj)
  local ok, v = pcall(function() return obj.currentTime end)
  return ok and v ~= nil
end

local function applyRect(obj, x, y, w, h)
  if type(obj.resize) == "function" then pcall(obj.resize, obj, w, h) end
  set(obj, "xScale", 1); set(obj, "yScale", 1)
  set(obj, "width", w); set(obj, "height", h)
  set(obj, "x", x); set(obj, "y", y)
end

local function applyScaled(obj, baseW, baseH, x, y, w, h)
  set(obj, "width", baseW); set(obj, "height", baseH)
  set(obj, "xScale", w / baseW); set(obj, "yScale", h / baseH)
  set(obj, "x", x); set(obj, "y", y)
end

local function snapshot(obj)
  local s = {}
  for _, k in ipairs({ "x", "y", "width", "height", "xScale", "yScale", "rotation", "alpha" }) do
    local ok, v = pcall(function() return obj[k] end)
    s[k] = ok and v or nil
  end
  return s
end

local function restoreRect(obj, s)
  if not s then return end
  if type(obj.resize) == "function" and s.width and s.height then pcall(obj.resize, obj, s.width, s.height) end
  for _, k in ipairs({ "xScale", "yScale", "width", "height", "x", "y", "rotation", "alpha" }) do
    if s[k] ~= nil then set(obj, k, s[k]) end
  end
end

local function setHidden(UI, names, hidden)
  for _, name in ipairs(names or {}) do
    local obj = UI and (surfaces[name] or (UI.sceneGroup and UI.sceneGroup[name]))
    if obj then set(obj, "isVisible", not hidden) end
  end
end

-- setOthersHidden(UI, activeName, hidden)
--
-- While one slot is full screen the other one and its chip are in the way: the
-- native view cannot be moved out of the frame (it ignores geometry after
-- create), so it is hidden instead — `isVisible` is the one property the native
-- wrappers do honour — and the chip goes with it. Everything comes back on close.
local function setOthersHidden(UI, activeName, hidden)
  for _, name in ipairs(state.layers or {}) do
    if name ~= activeName then
      local obj = surface(name, UI)
      if obj then set(obj, "isVisible", not hidden) end
      local chip = chips[name]
      if chip then set(chip, "isVisible", not hidden) end
    end
  end
end

-- chips -------------------------------------------------------------------

local function dropChip(name)
  local chip = chips[name]
  if chip then pcall(function() chip:removeSelf() end); chips[name] = nil end
end

--- An icon button, not a text button: on the latest page there are two native views side by side and
--- "FULL / FULL" said nothing about which one it would open. The glyph says it (play = movie, page =
--- report) and the label stays for anyone reading a screenshot.
local function chipGlyph(g, kind, x, size)
  if kind == "video" then
    local half = size * 0.34
    local triangle = display.newPolygon(g, x, 0, { -half, -half, -half, half, half * 1.35, 0 })
    triangle:setFillColor(0.44, 0.82, 0.68)
  elseif kind == "web" then
    local frame = display.newRect(g, x, 0, size * 0.78, size)
    frame:setFillColor(1, 1, 1, 0.18)
    frame.strokeWidth = 1
    frame:setStrokeColor(0.44, 0.82, 0.68, 0.9)
    for i = 0, 1 do
      local line = display.newRect(g, x, -size * 0.18 + i * size * 0.3, size * 0.5, 1)
      line:setFillColor(0.44, 0.82, 0.68, 0.9)
    end
  end
end

local function makeChip(label, w, h, onTap, icon)
  local g = display.newGroup()
  g.name = "fullscreen_chip_" .. tostring(icon or label)
  display.newRect(g, 0, 0, w, h):setFillColor(0.11, 0.16, 0.21, 0.95)
  local textX = 0
  if icon then
    local glyphSize = h * 0.62
    chipGlyph(g, icon, -w * 0.5 + glyphSize * 0.75 + 4, glyphSize)
    textX = glyphSize * 0.55
  end
  local text = display.newText({ parent = g, text = label, font = native.systemFontBold, fontSize = 9 })
  text:setFillColor(0.44, 0.82, 0.68)
  text.x = textX
  g:addEventListener("tap", function() onTap(); return true end)
  return g
end

-- layout ------------------------------------------------------------------

local function layout()
  local UI = state.UI
  for _, name in ipairs(state.layers or {}) do
    local x, y, w, h = slotRect(name, UI)
    local obj = UI and surface(name, UI)
    if x and obj and obj ~= state.obj then
      if isVideo(obj) then applyScaled(obj, w, h, x, y, w, h) else applyRect(obj, x, y, w, h) end
    end
  end
  for _, hotspot in ipairs(state.hotspots or {}) do
    local name = hotspot.name or hotspot
    local x, y, w, h = slotRect(name, UI)
    local chip = chips[name]
    if x and chip then chip.x, chip.y = x, y + h * 0.5 + 12 end
  end
  if not state.obj then dropChip("__close"); return end

  local x, y, w, h = stageRect()
  local strip = (state.opts and state.opts.strip)
  if strip == nil then strip = (UI and UI.sceneGroup) and DEFAULT_STRIP or 0 end

  if state.baseW and state.baseW > 0 then
    applyScaled(state.obj, state.baseW, state.baseH, x, y - strip * 0.5, w, h - strip)
  else
    applyRect(state.obj, x, y - strip * 0.5, w, h - strip)
  end

  if strip > 0 and UI and UI.sceneGroup then
    local close = chips["__close"]
    if not close then
      close = makeChip("CLOSE", 66, strip - 8, function() M.close(UI) end)
      UI.sceneGroup:insert(close)
      chips["__close"] = close
    end
    close.x, close.y = x, y + h * 0.5 - strip * 0.5
    pcall(function() close:toFront() end)
  end
  pcall(function() state.obj:toFront() end)
end

-- surfaces ----------------------------------------------------------------

function M.publish(book, page, classes)
  local count = 0
  for name, class in pairs(classes or {}) do
    local ok, mod = pcall(require, "App." .. tostring(book) .. ".components."
      .. tostring(page) .. ".layers." .. name .. "_" .. class)
    if ok and type(mod) == "table" and type(mod.create) == "function" then
      local create = mod.create
      mod.create = function(self, sceneUI)
        create(self, sceneUI)
        if self.obj then surfaces[name] = self.obj end
      end
      count = count + 1
    else
      print("[fullscreen] cannot patch " .. name .. "_" .. tostring(class) .. ": " .. tostring(mod))
    end
  end
  return count
end

function M.register(name, obj)
  if name and obj then surfaces[name] = obj end
  return obj
end

function M.surface(name) return surfaces[name] end

-- public ------------------------------------------------------------------

function M.close(UI)
  if not state.obj then return false end
  restoreRect(state.obj, state.saved)
  setHidden(UI or state.UI, state.opts and state.opts.hide, false)
  setOthersHidden(UI or state.UI, state.name, false)
  dropChip("__close")
  state.obj, state.saved, state.name, state.baseW, state.baseH = nil, nil, nil, nil, nil
  layout()
  return true
end

function M.toggle(obj, opts)
  opts = opts or state.opts or {}
  local UI = opts.UI or state.UI
  if type(obj) == "string" then
    local name = obj
    obj = surface(name, UI)
    opts.name = opts.name or name
    if not obj then print("[fullscreen] no layer named " .. name); return nil end
  end
  if not obj then return nil end
  if state.obj == obj then M.close(UI); return "restored" end
  if state.obj then M.close(UI) end

  state.UI, state.opts, state.obj, state.name = UI, opts, obj, opts.name
  state.saved = snapshot(obj)
  local sx, sy, sw, sh = slotRect(opts.name, UI)
  if state.saved.width == nil and sx then
    state.saved.x, state.saved.y, state.saved.width, state.saved.height = sx, sy, sw, sh
    state.saved.xScale, state.saved.yScale = 1, 1
  end
  if isVideo(obj) and state.saved.width and state.saved.width > 0 then
    state.baseW, state.baseH = state.saved.width, state.saved.height
  end

  setHidden(UI, opts.hide, true)
  set(obj, "isVisible", true)
  setOthersHidden(UI, opts.name, true)
  layout()
  return "fullscreen"
end

-- arm(UI, opts) -> layers armed, chips placed
function M.arm(UI, opts)
  opts = opts or {}
  UI = UI or {}
  state.UI = UI
  state.layers = opts.layers or state.layers
  state.hotspots = opts.hotspots or state.hotspots

  local armed = 0
  for _, name in ipairs(opts.layers or {}) do
    local obj = surface(name, UI)
    if obj then
      local ok = pcall(function()
        obj:addEventListener("tap", function(event)
          if event.phase == "began" or event.phase == nil then
            M.toggle(obj, { UI = UI, hide = opts.hide, name = name })
          end
          return true
        end)
      end)
      if ok then armed = armed + 1 else print("[fullscreen] " .. name .. " refuses tap") end
    else
      print("[fullscreen] no layer named " .. name)
    end
  end

  for _, hotspot in ipairs(opts.hotspots or {}) do
    local name, label = hotspot.name or hotspot, hotspot.label or "FULL"
    local icon = type(hotspot) == "table" and hotspot.icon or nil
    local x, y, w, h = slotRect(name, UI)
    if x and UI.sceneGroup then
      dropChip(name)
      local chip = makeChip(label, math.min(w, CHIP_W), CHIP_H, function()
        M.toggle(name, { UI = UI, hide = opts.hide, name = name })
      end, icon)
      chip.x, chip.y = x, y + h * 0.5 + 12
      UI.sceneGroup:insert(chip)
      chips[name] = chip
    end
  end
  return armed
end

M.layout = layout

function M.chip(name) return chips[name] end
function M.state() return state.obj, state.saved end

return M
