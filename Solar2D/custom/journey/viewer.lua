-- custom/journey/viewer.lua — the store's two native surfaces, HTML and MP4 (design §8, UI ref §4.0).
--
-- Measured constraints, all re-measured 2026-12-02 (Simulator 3.0.0 build 2026.3736, iPhone 6 skin):
--   * `native.newWebView` and `native.newVideo` are addressed by their CENTRE. Passing a rect's corner
--     puts the view's centre on that corner — that was issue #2, not a platform fault.
--   * geometry written AFTER create IS honoured (`v.x = 60` and `v:translate(dx, dy)` both move the
--     view). What is not honoured is a resize: a video object has no `resize` method at all.
--   * native views are NOT clipped to the content area. They draw across the whole Simulator window,
--     over the skin, so "offscreen" means far outside the window, not just outside the content rect.
--   * a tap never reaches a native view, so the controls live in the strip the surface never covers.
--
-- So a surface is hidden by PARKING it off-window, never by destroying it: the web view keeps its
-- DOM and scroll position, the movie keeps its playback position, and STORY↔VIDEO stops re-fetching
-- the page. Destroy happens only when the journey changes, on rotation (the rect must change and
-- there is no resize), and on close.

local paths = require("custom.journey.paths")
local ui = require("custom.journey.ui")

local M = {}

local VIDEO_ASPECT = 9 / 16
local PARK = 8        -- park this many content areas away; the window is only ~1.3 of them

local state = { id = nil, kind = "html", record = nil, web = nil, video = nil,
                backdrop = nil, chips = nil, debounce = nil }

local function log(fmt, ...)
  print("[journey] viewer " .. string.format(fmt, ...))
end

local function stage()
  local ok, s = pcall(function() return display.getCurrentStage() end)
  if ok and s then return s end
  return display.currentStage
end

--- The movie's rect: the surface, letterboxed to the clip's shape, returned as the CENTRE the
--- native view anchors on plus the size to ask for.
local function videoRect()
  local x, y, w, h = ui.surface()
  local vh = math.min(h, w * VIDEO_ASPECT)
  local vw = math.min(w, vh / VIDEO_ASPECT)
  return x + w * 0.5, y + h * 0.5, vw, vh
end

local function park(surface)
  if not surface then return end
  pcall(function() surface:pause() end)
  local w = display.contentWidth or 320
  local h = display.contentHeight or 480
  pcall(function() surface.x = -PARK * w end)
  pcall(function() surface.y = -PARK * h end)
end

local function unpark(surface, cx, cy)
  if not surface then return end
  pcall(function() surface.x = cx end)
  pcall(function() surface.y = cy end)
  pcall(function() surface:play() end)
end

local function ensureWeb()
  if not state.web then
    local x, y, w, h = ui.surface()
    local cx, cy = x + w * 0.5, y + h * 0.5
    state.web = native.newWebView(cx, cy, w, h)
    state.web:request("journeys/" .. state.id .. "/journey.html", system.ApplicationSupportDirectory)
    log("html id=%s centre=%.0f,%.0f size=%.0fx%.0f", tostring(state.id), cx, cy, w, h)
  end
  return state.web
end

local function ensureVideo()
  if not state.video then
    local cx, cy, vw, vh = videoRect()
    state.video = native.newVideo(cx, cy, vw, vh)
    state.video:load("journeys/" .. state.id .. "/journey.mp4", system.ApplicationSupportDirectory)
    state.video:play()
    log("video id=%s centre=%.0f,%.0f size=%.0fx%.0f", tostring(state.id), cx, cy, vw, vh)
  end
  return state.video
end

--- The backdrop covers the whole content area, strip included: the page underneath keeps drawing
--- its own chip row, and one strip with two rows in it is a bug (UI ref §4.0). The viewer's chips are
--- inserted after it, so they stay visible.
local function ensureBackdrop()
  -- the ACTUAL content area: a safe-only backdrop leaves the notch-side margins to the page, which
  -- is what showed a strip of paper between the viewer's chips in landscape
  local w, h, x, y = ui.viewport()
  -- rotation changes the content area: a backdrop kept at the old size leaves a strip of the page
  -- (and of its white cards) visible in landscape
  if state.backdrop then
    if state.backdrop.width == w and state.backdrop.height == h then return state.backdrop end
    pcall(function() state.backdrop:removeSelf() end)
    state.backdrop = nil
  end
  local rect = display.newRect(x + w * 0.5, y + h * 0.5, w, h)
  rect:setFillColor(ui.BACKDROP[1], ui.BACKDROP[2], ui.BACKDROP[3], 1)
  stage():insert(rect)
  state.backdrop = rect
  return rect
end

local function buildChips()
  if state.chips then state.chips:removeSelf() state.chips = nil end
  local px, py, pw = ui.plate()
  local sy = ui.stripCentreY()
  local W = 88
  local group = display.newGroup()
  stage():insert(group)


  local function chip(cx, label, active, onTap)
    local c = ui.chip{ x = cx, y = sy, width = W, label = label,
      fill = active and { 0.15, 0.4, 0.85, 0.95 } or nil, onTap = onTap }
    group:insert(c)
  end

  -- placed by edge: STORY at the plate's left edge, CLOSE at its right edge, VIDEO six to the right
  chip(px + W * 0.5, "STORY", state.kind == "html", function() M.show("html") end)
  chip(px + W + 6 + W * 0.5, "VIDEO", state.kind == "video", function() M.show("video") end)
  chip(px + pw - W * 0.5, "CLOSE", false, function() M.close() end)
  state.chips = group
end

local function destroySurfaces()
  if state.web then pcall(function() state.web:removeSelf() end) state.web = nil end
  if state.video then pcall(function() state.video:removeSelf() end) state.video = nil end
end

local function destroyAll()
  destroySurfaces()
  if state.backdrop then pcall(function() state.backdrop:removeSelf() end) state.backdrop = nil end
  if state.chips then pcall(function() state.chips:removeSelf() end) state.chips = nil end
end

local function rebuild()
  if not state.id then return end
  ensureBackdrop()
  if state.kind == "html" then
    park(state.video)
    local x, y, w, h = ui.surface()
    unpark(ensureWeb(), x + w * 0.5, y + h * 0.5)
  else
    park(state.web)
    local cx, cy = videoRect()
    unpark(ensureVideo(), cx, cy)
  end
  buildChips()
  log("open id=%s kind=%s", tostring(state.id), state.kind)
end

function M.show(kind)
  if not state.id or (kind ~= "html" and kind ~= "video") then return end
  if state.kind == kind and (state.web or state.video) then return end
  state.kind = kind
  rebuild()
end

function M.open(id, kind)
  local journey = require("custom.journey")
  local index = journey.index()
  local record = index and index.downloads[id]
  if not record or record.status ~= "complete" then
    log("refused id=%s status=%s", tostring(id), tostring(record and record.status))
    return false, "not_complete"
  end
  if not paths.exists(paths.join("journeys", id, "journey.html")) then
    log("refused id=%s (html missing on disk)", tostring(id))
    return false, "missing"
  end
  if state.id and state.id ~= id then destroyAll() end   -- a new journey needs new files
  state.id = id
  state.kind = kind or "html"
  state.record = record
  rebuild()
  return true
end

--- Idempotent: page components call it from `didHide`, the CLOSE chip calls it too.
function M.close()
  if state.debounce then timer.cancel(state.debounce) state.debounce = nil end
  if state.id then log("close id=%s", tostring(state.id)) end
  destroyAll()
  state.id, state.record, state.kind = nil, nil, "html"
end

function M.isOpen()
  return state.id ~= nil
end

function M.currentId()
  return state.id
end

--- Rotation: destroy + recreate, debounced, never a resize (there is no resize).
function M.onOrientation()
  if not state.id or state.debounce then return end
  state.debounce = timer.performWithDelay(150, function()
    state.debounce = nil
    -- everything, in reverse order: the rect must change (park keeps the old size), and a surface
    -- left alive across the rotation is drawn where the old coordinate space was
    destroyAll()
    rebuild()
  end)
end

return M
