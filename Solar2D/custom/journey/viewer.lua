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
--
-- The movie's transport (issue #7) lives in a band of its own: the bottom `TRANSPORT_H` of the
-- surface, directly above the strip. The movie is letterboxed into what is left, so the band sits at
-- the same y in portrait and landscape and nothing native is ever drawn over it (a tap never reaches
-- a native view — KNOWN-ISSUES §5). Nothing else may claim that band.

local paths = require("custom.journey.paths")
local ui = require("custom.journey.ui")

local M = {}

local VIDEO_ASPECT = 9 / 16
local PARK = 8        -- park this many content areas away; the window is only ~1.3 of them

local TRANSPORT_H = 34      -- the movie's control band, reserved above the strip
local SEEK_MIN_MS = 90      -- seek() on every "moved" is janky on device; throttle to this

local state = { id = nil, kind = "html", record = nil, web = nil, video = nil,
                backdrop = nil, chips = nil, debounce = nil,
                transport = nil, playing = false }

local function log(fmt, ...)
  print("[journey] viewer " .. string.format(fmt, ...))
end

local function stage()
  local ok, s = pcall(function() return display.getCurrentStage() end)
  if ok and s then return s end
  return display.currentStage
end

--- The movie's rect: what is left of the surface once the transport band is reserved, letterboxed
--- to the clip's shape, returned as the CENTRE the native view anchors on plus the size to ask for.
local function videoRect()
  local x, y, w, h = ui.surface()
  local band = math.min(TRANSPORT_H, h * 0.5)
  local vh = math.min(h - band, w * VIDEO_ASPECT)
  local vw = math.min(w, vh / VIDEO_ASPECT)
  return x + w * 0.5, y + (h - band) * 0.5, vw, vh
end

--- The transport band: inside the surface, directly above the strip. Returned as x, centre y, w, h.
local function transportBand()
  local x, y, w, h = ui.surface()
  local margin = ui.margin()
  local band = math.min(TRANSPORT_H, h * 0.5)
  return x + margin, y + h - band * 0.5, w - margin * 2, band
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
    -- the viewer owns its own web view, so it needs the Android file-access flag too — this is the
    -- report a DOWNLOADED journey opens, and without it the page stops at ERR_ACCESS_DENIED
    require("custom.journey.web_access").open(state.web,
      "journeys/" .. state.id .. "/journey.html", system.ApplicationSupportDirectory)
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

--- The movie's transport (issue #7): seekbar, play/pause/replay, elapsed / total.
--
-- Four rules, each one learned from how this app already draws chrome:
--
--   * it is built and destroyed with the video surface, never toggled — a listener left behind is a
--     listener per page visit (the acceptance criterion is "no `enterFrame` listener after close");
--   * `enterFrame` does nothing while the surface is parked (the transport does not exist then) and
--     nothing while the user is dragging the seekbar, or the knob fights the finger;
--   * `totalTime` is 0 until the "ready" phase, so the seekbar is inert until it reads a duration;
--   * words, not media glyphs: a system font is not guaranteed to carry ▶ on every platform, and a
--     missing glyph is a tofu box the size of the button.
local function mmss(seconds)
  local total = math.floor((tonumber(seconds) or 0) + 0.5)
  if total < 0 then total = 0 end
  return string.format("%d:%02d", math.floor(total / 60), total % 60)
end

local function duration()
  local video = state.video
  if not video then return 0 end
  local ok, t = pcall(function() return video.totalTime end)
  t = ok and tonumber(t) or nil
  if t and t > 0 then return t end
  return 0
end

local function position()
  local video = state.video
  if not video then return 0 end
  local ok, t = pcall(function() return video.currentTime end)
  t = ok and tonumber(t) or nil
  if t and t > 0 then return t end
  return 0
end

--- Draw the knob and the fill at `fraction` of the track. 0..1, clamped.
local function showFraction(t, fraction)
  fraction = math.max(0, math.min(1, fraction or 0))
  local seek = t.seek
  if not (seek and seek.knob) then return fraction end
  seek.knob.x = seek.x + seek.w * fraction
  seek.fill.width = math.max(1, seek.w * fraction)
  return fraction
end

local function showTime(t)
  if not t.time then return end
  local total = duration()
  local now = math.min(position(), total > 0 and total or position())
  local text = mmss(now) .. " / " .. mmss(total)
  if text ~= t.shownTime then
    t.shownTime = text
    t.time.text = text
  end
end

local function showPlaying(t)
  if not t.buttonLabel then return end
  local label = t.ended and "REPLAY" or (state.playing and "PAUSE" or "PLAY")
  if label ~= t.shownLabel then
    t.shownLabel = label
    t.buttonLabel.text = label
  end
end

local function seekTo(t, fraction, force)
  local video = state.video
  local total = duration()
  if not (video and total > 0) then return end
  local now = system.getTimer()
  if not force and t.seek.lastSeek and (now - t.seek.lastSeek) < SEEK_MIN_MS then return end
  t.seek.lastSeek = now
  t.ended = false
  pcall(function() video:seek(total * fraction) end)
  showFraction(t, fraction)
  showTime(t)
  showPlaying(t)
end

local function setFraction(t, fraction, force)
  fraction = math.max(0, math.min(1, fraction or 0))
  showFraction(t, fraction)
  seekTo(t, fraction, force)
  return fraction
end

--- Where a touch on the hit rect is on the track: 0..1, clamped.
local function fractionAt(hit, event, seekW)
  local lx = hit:contentToLocal(event.x, event.y)
  return math.max(0, math.min(1, (lx + seekW * 0.5) / seekW))
end

--- One truth for the bar: the clock. A rebuilt surface, a resumed clip and a drag all end here, so a
--- movie that is already at its end can never present a PLAY button that does nothing.
local function syncClock(t)
  local total = duration()
  local now = position()
  if total > 0 and now >= total - 0.25 then
    t.ended = true
    state.playing = false
    showFraction(t, 1)
  elseif total > 0 then
    showFraction(t, now / total)
  else
    showFraction(t, 0)
  end
  showTime(t)
  showPlaying(t)
end

--- One end stop: a scrub that lands on the last pixel is the end of the clip, and a clip that has
--- ended must not be "resumed" by letting go of the knob — that would play the last frame forever.
local function landScrub(t, fraction, video)
  t.seek.dragging = false
  local wasPlaying = t.seek.wasPlaying
  t.seek.wasPlaying = nil
  if fraction >= 0.999 then
    t.ended = true
    state.playing = false
    pcall(function() video:pause() end)
  elseif wasPlaying then
    -- a scrub during playback resumes where it was left; a pause stays paused
    pcall(function() video:play() end)
    state.playing = true
  end
  showPlaying(t)
end

--- Called once per frame while the movie page is up. It must stay cheap.
local function updateTransport(t)
  if state.transport ~= t or state.kind ~= "video" then return end
  if t.seek.dragging then return end          -- the finger owns the knob
  local total = duration()
  if total <= 0 then return end               -- not "ready" yet; the bar stays at 0
  local now = position()
  showFraction(t, now / total)
  -- the readout is a per-second thing, not a per-frame one
  local second = math.floor(now)
  if second ~= t.shownSecond or total ~= t.shownTotal then
    t.shownSecond, t.shownTotal = second, total
    showTime(t)
  end
end

local function togglePlay(t)
  local video = state.video
  if not video then return end
  if t.ended then
    -- a clip that ran out is rewound first: play() on an ended video does nothing
    t.ended = false
    pcall(function() video:seek(0) end)
    pcall(function() video:play() end)
    state.playing = true
    showFraction(t, 0)
  elseif state.playing then
    pcall(function() video:pause() end)
    state.playing = false
  else
    pcall(function() video:play() end)
    state.playing = true
  end
  showPlaying(t)
  showTime(t)
  log("transport %s at %s", state.playing and "play" or "pause", mmss(position()))
end

local function destroyTransport()
  local t = state.transport
  if not t then return end
  state.transport = nil
  state.playing = false
  if t.enterFrame then
    Runtime:removeEventListener("enterFrame", t.enterFrame)
    t.enterFrame = nil
  end
  if t.videoListener and t.video then
    pcall(function() t.video:removeEventListener("video", t.videoListener) end)
    t.videoListener, t.video = nil, nil
  end
  if t.group then pcall(function() t.group:removeSelf() end) t.group = nil end
end

local function buildTransport()
  destroyTransport()
  local video = state.video
  if not video then return end

  local bx, by, bw, bh = transportBand()
  local group = display.newGroup()
  stage():insert(group)

  local t = { group = group, video = video, seek = {}, ended = false }
  state.transport = t

  -- play / pause / replay, at the band's left edge
  local buttonW, buttonH = 62, 24
  local button = ui.chip{ x = bx + buttonW * 0.5, y = by, width = buttonW, height = buttonH,
    label = state.playing and "PAUSE" or "PLAY",
    onTap = function() togglePlay(t) end }
  group:insert(button)
  t.button, t.buttonLabel = button, button.label
  t.shownLabel = state.playing and "PAUSE" or "PLAY"

  -- elapsed / total, right-aligned on the band's right edge (anchorX keeps the edge fixed while the
  -- string grows)
  local timeW = 78
  local time = display.newText{ parent = group, text = mmss(position()) .. " / " .. mmss(duration()),
    x = bx + bw, y = by, font = native.systemFontBold, fontSize = 10 }
  time.anchorX = 1
  time:setFillColor(0.72, 0.75, 0.80)
  t.time = time
  t.shownTime = time.text

  -- the seekbar: track, fill, knob, and one invisible hit rect — that rect is the touch target, so
  -- the finger can be 14 pt above the 4 pt line
  local seekX = bx + buttonW + 10
  local seekW = math.max(40, (bx + bw) - timeW - 10 - seekX)
  local track = display.newRoundedRect(group, seekX + seekW * 0.5, by, seekW, 4, 2)
  track:setFillColor(0.30, 0.33, 0.38)
  track.isHitTestable = false
  local fill = display.newRect(group, seekX, by, 1, 4)
  fill.anchorX, fill.x = 0, seekX
  fill:setFillColor(0.30, 0.62, 0.98)
  fill.isHitTestable = false
  local knob = display.newCircle(group, seekX, by, 6)
  knob:setFillColor(0.95, 0.96, 0.98)
  knob.isHitTestable = false
  local hit = display.newRect(group, seekX + seekW * 0.5, by, seekW, math.min(bh, 28))
  hit:setFillColor(1, 1, 1, 0.01)     -- invisible, but still a hit target
  hit.isHitTestable = true

  t.seek = { x = seekX, w = seekW, track = track, fill = fill, knob = knob, hit = hit,
             dragging = false, lastSeek = nil }

  hit:addEventListener("touch", function(event)
    if event.phase == "began" then
      t.seek.dragging = true
      t.seek.wasPlaying = state.playing
      setFraction(t, fractionAt(hit, event, seekW), true)
    elseif event.phase == "moved" then
      t.seek.dragging = true
      setFraction(t, fractionAt(hit, event, seekW), false)
    elseif event.phase == "ended" or event.phase == "cancelled" then
      landScrub(t, setFraction(t, fractionAt(hit, event, seekW), true), video)
    end
    return true
  end)

  -- "ready" is when totalTime stops being 0. It is also the only place a *rebuilt* transport can
  -- learn it inherited a clip that is already finished: STORY→VIDEO reuses the same movie object
  -- (no new "ready"), and without this the bar showed PLAY at 1:27 and the button did nothing.
  t.videoListener = function(event)
    local phase = event and event.phase
    if phase == "ready" then
      t.shownSecond, t.shownTotal = nil, nil
      syncClock(t)
      log("transport ready total=%s at %s", mmss(duration()), mmss(position()))
    elseif phase == "ended" then
      t.ended = true
      state.playing = false
      t.seek.lastSeek = nil
      -- the finger owns the knob: a clip that runs out mid-drag must not yank the knob to 100 %
      if not t.seek.dragging then
        showFraction(t, 1)
        showTime(t)
      end
      showPlaying(t)
      log("transport ended")
    end
  end
  pcall(function() video:addEventListener("video", t.videoListener) end)

  t.enterFrame = function() updateTransport(t) end
  Runtime:addEventListener("enterFrame", t.enterFrame)

  -- a reused movie object never fires "ready" again, so take the clock's word at build time too
  if duration() > 0 then syncClock(t) end

  log("transport band centre=%.0f,%.0f width=%.0f seek=%.0f", bx + bw * 0.5, by, bw, seekW)
  showPlaying(t)
  return t
end

local function destroySurfaces()
  if state.web then pcall(function() state.web:removeSelf() end) state.web = nil end
  if state.video then pcall(function() state.video:removeSelf() end) state.video = nil end
end

local function destroyAll()
  destroyTransport()
  destroySurfaces()
  if state.backdrop then pcall(function() state.backdrop:removeSelf() end) state.backdrop = nil end
  if state.chips then pcall(function() state.chips:removeSelf() end) state.chips = nil end
end

local function rebuild()
  if not state.id then return end
  -- the transport is rebuilt, never retargeted: a stale listener or a knob bound to a destroyed
  -- video object is exactly the leak the acceptance criteria forbid
  destroyTransport()
  ensureBackdrop()
  if state.kind == "html" then
    park(state.video)
    local x, y, w, h = ui.surface()
    unpark(ensureWeb(), x + w * 0.5, y + h * 0.5)
  else
    park(state.web)
    local cx, cy = videoRect()
    unpark(ensureVideo(), cx, cy)
    state.playing = true          -- unpark() resumes the movie
  end
  buildChips()
  if state.kind == "video" then buildTransport() end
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

--- The transport, and the two ways a scripted gate drives it.
--
-- KNOWN-ISSUES §19: the Simulator delivers no synthetic taps to Corona objects, so a gate cannot
-- press the button or drag the knob. These three go through the same functions the button and the
-- seekbar's touch listener use — not a parallel implementation that could pass while the UI fails.
function M.transportState()
  local t = state.transport
  if not t then return nil end
  local fraction = 0
  if t.seek and t.seek.w and t.seek.w > 0 and t.seek.knob then
    fraction = (t.seek.knob.x - t.seek.x) / t.seek.w
  end
  return { playing = state.playing, ended = t.ended, dragging = t.seek.dragging,
           position = position(), duration = duration(), fraction = fraction,
           label = t.shownLabel, time = t.shownTime }
end

function M.transportToggle()
  if state.transport then togglePlay(state.transport) end
  return M.transportState()
end

--- `dragging` = true is a finger down on the track, false is the finger lifting (the seekbar's
--- began/moved and ended/cancelled paths respectively).
function M.transportSeek(fraction, dragging)
  local t = state.transport
  if not (t and state.video) then return nil end
  if dragging then
    if not t.seek.dragging then
      t.seek.dragging = true
      t.seek.wasPlaying = state.playing
    end
    setFraction(t, fraction, true)
  elseif t.seek.dragging then
    landScrub(t, setFraction(t, fraction, true), state.video)
  else
    setFraction(t, fraction, true)
  end
  return M.transportState()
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
