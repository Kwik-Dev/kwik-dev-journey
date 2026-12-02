-- custom/journey/viewer.lua — full-plate HTML and MP4, played from Application Support (design §8).
--
-- Four measured constraints decide the shape of this module:
--   * a native view ignores geometry assigned after create (KNOWN-ISSUES §3), so rotation is
--     destroy + recreate, debounced 150 ms — never a resize;
--   * a tap never reaches a native view (§5), so STORY / VIDEO / CLOSE live in the 34 px strip
--     below the surface;
--   * `isVisible` is honoured, geometry is not, so a hidden surface is destroyed rather than moved;
--   * `native.newWebView` places by its CENTRE, `native.newVideo` by its origin (§12, §13).
--
-- It refuses to open an entry that is not `complete`: a partial file is never playable (design §14).

local paths = require("custom.journey.paths")
local ui = require("custom.journey.ui")

local M = {}

local state = { id = nil, kind = "html", record = nil, web = nil, video = nil, chips = nil,
                debounce = nil }

local function log(fmt, ...)
  print("[journey] viewer " .. string.format(fmt, ...))
end

local function surfaceRect()
  local x, y, w, h = ui.plate()
  return x, y, w, h - ui.STRIP
end

local function destroySurface(kind)
  if kind == "html" and state.web then state.web:removeSelf() state.web = nil end
  if kind == "video" and state.video then state.video:removeSelf() state.video = nil end
end

local function destroyAll()
  destroySurface("html")
  destroySurface("video")
  if state.chips then state.chips:removeSelf() state.chips = nil end
end

local function ensureSurface(kind)
  local x, y, w, h = surfaceRect()
  if kind == "html" then
    destroySurface("video")
    if not state.web then
      state.web = native.newWebView(x + w * 0.5, y + h * 0.5, w, h)
      state.web:request("journeys/" .. state.id .. "/journey.html",
        system.ApplicationSupportDirectory)
    end
  else
    destroySurface("html")
    if not state.video then
      -- `native.newVideo` ignored both its x and y at create on this build (the clip drew at the
      -- window's top-left whatever was passed — KNOWN-ISSUES §19), so the viewer uses the `media`
      -- library, whose object is an ordinary display object and lands where it is told.
      -- Measured (KNOWN-ISSUES §19): `native.newVideo` keeps the SIZE it is given and discards the
      -- POSITION, drawing at the window's top-left. So the viewer gives it the whole width and the
      -- clip's own aspect, which is the one rect where "ignored position" and "intended position"
      -- are the same thing — and puts its chips in the band underneath rather than inside the plate.
      local videoW = display.contentWidth
      local videoH = math.min(math.floor(videoW * 9 / 16), display.contentHeight - ui.STRIP - 8)
      local relative = "journeys/" .. state.id .. "/journey.mp4"
      state.video = native.newVideo(0, 0, videoW, videoH)
      state.video:load(relative, system.ApplicationSupportDirectory)
      pcall(function() state.video:play() end)
      -- try the three escape hatches the plugin's own comment mentions: resize, then a translate to
      -- the plate. KNOWN-ISSUES §3 says geometry writes are ignored; this measures whether ANY of
      -- them still moves a native view that was created at 0,0.
      pcall(function() state.video:resize(videoW, videoH) end)
      pcall(function() state.video:translate(ui.plate()) end)
      state.videoHeight = videoH
      log("video id=%s rect=%dx%d at 0,0 (position ignored by the platform)", tostring(state.id),
        videoW, videoH)
    end
  end
end

local function buildChips()
  local x, y, w, h = ui.plate()
  local stripY = y + h - ui.STRIP * 0.5 + 2
  if state.kind == "video" and state.videoHeight then
    -- the movie occupies the top of the window, so the controls move below it
    stripY = math.min(stripY, display.contentHeight - ui.STRIP * 0.5)
    if (display.contentHeight - state.videoHeight) > ui.STRIP then
      stripY = state.videoHeight + ui.STRIP * 0.5
    end
  end
  if state.chips then state.chips:removeSelf() end
  state.chips = display.newGroup()

  local function chip(offset, label, active, onTap)
    local group = ui.chip{ x = x + offset, y = stripY, width = 88, label = label,
      fill = active and { 0.15, 0.4, 0.85, 0.95 } or nil, onTap = onTap }
    state.chips:insert(group)
    return group
  end

  chip(52, "STORY", state.kind == "html", function() M.show("html") end)
  chip(146, "VIDEO", state.kind == "video", function() M.show("video") end)
  chip(w - 52, "CLOSE", false, function() M.close() end)
end

local function rebuild()
  if not state.id then return end
  destroyAll()
  ensureSurface(state.kind)
  buildChips()
  log("open id=%s kind=%s", state.id, state.kind)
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
  M.close()
  state.id = id
  state.kind = kind or "html"
  state.record = record
  rebuild()
  return true
end

function M.close()
  if state.debounce then timer.cancel(state.debounce) state.debounce = nil end
  destroyAll()
  if state.id then log("close id=%s", state.id) end
  state.id, state.record, state.kind = nil, nil, "html"
end

function M.isOpen()
  return state.id ~= nil
end
function M.currentId()
  return state.id
end

--- Rotation: destroy + recreate, debounced, never a resize (§3, T-6.3).
function M.onOrientation()
  if not state.id or state.debounce then return end
  state.debounce = timer.performWithDelay(150, function()
    state.debounce = nil
    rebuild()
  end)
end

return M
