-- tests/viewer_spec.lua — the movie's transport (issue #7), without a Simulator.
--
-- `viewer.lua` is not a pure module: it builds display objects and talks to `native.newVideo`, so
-- the suite supplies the smallest Corona that can be lied to — groups, rects, a stage, an
-- enterFrame registry and a video object whose clock the test owns. What it asserts is the part a
-- screenshot cannot show: the enterFrame listener count, which phases are suppressed, and whether
-- seeking, ending and closing leave anything behind.

--- A display object: enough of the real one for `ui.chip`, the seekbar and `removeSelf`.
local function newObject(kind, parent, x, y, w, h)
  local o = {
    kind = kind, x = x or 0, y = y or 0, width = w or 0, height = h or 0,
    anchorX = 0.5, anchorY = 0.5, isVisible = true, isHitTestable = false,
    text = nil, children = {}, listeners = {}, removed = false,
  }
  function o:insert(child)
    child.parent = self
    self.children[#self.children + 1] = child
    return child
  end
  function o:removeSelf()
    self.removed = true
    if self.parent then
      for i, child in ipairs(self.parent.children) do
        if child == self then table.remove(self.parent.children, i) break end
      end
      self.parent = nil
    end
  end
  function o:setFillColor() end
  function o:setStrokeColor() end
  function o:toFront() end
  function o:addEventListener(name, fn) self.listeners[name] = fn end
  function o:removeEventListener(name, fn)
    if self.listeners[name] == fn then self.listeners[name] = nil end
  end
  -- the group is at the origin, so "content" is the object's own coordinates shifted by its centre
  function o:contentToLocal(px) return px - self.x end
  if parent then parent:insert(o) end
  return o
end

--- The fake Corona the spec installs, and what it remembers.
local fake = { objects = {}, frames = {}, videos = {} }

local function reset()
  fake.objects, fake.frames, fake.videos, fake.now = {}, {}, {}, 0

  local stage = newObject("stage")

  _G.display = {
    contentWidth = 375, contentHeight = 734,
    actualContentWidth = 375, actualContentHeight = 812,
    screenOriginX = 0, screenOriginY = 0,
    safeActualContentWidth = 375, safeActualContentHeight = 734,
    safeScreenOriginX = 0, safeScreenOriginY = 44,
    getCurrentStage = function() return stage end,
    newGroup = function(parent)
      local o = newObject("group", parent)
      fake.objects[#fake.objects + 1] = o
      return o
    end,
    newRoundedRect = function(_, x, y, w, h)
      local o = newObject("rounded", nil, x, y, w, h)
      fake.objects[#fake.objects + 1] = o
      return o
    end,
    newText = function(options)
      local o = newObject("text", nil, options.x, options.y, 0, 0)
      o.text = options.text
      if options.parent then options.parent:insert(o) end
      fake.objects[#fake.objects + 1] = o
      return o
    end,
  }
  -- display.newRect/newCircle are called as `display.newX(parent, …)` by this code, and as
  -- `display.newX(x, y, …)` by the real API when no parent is wanted
  display.newRect = function(first, x, y, w, h)
    local parent = type(first) == "table" and first or nil
    if parent then x, y, w, h = x, y, w, h end
    local o = newObject("rect", nil, x, y, w, h)
    if parent and parent.insert then parent:insert(o) end
    fake.objects[#fake.objects + 1] = o
    return o
  end
  display.newCircle = function(first, x, y, r)
    local parent = type(first) == "table" and first or nil
    local o = newObject("circle", nil, x, y, r * 2, r * 2)
    if parent and parent.insert then parent:insert(o) end
    fake.objects[#fake.objects + 1] = o
    return o
  end

  -- colon-called, like the real one: `Runtime:addEventListener(name, fn)`
  _G.Runtime = {}
  function Runtime.addEventListener(_, name, fn)
    if name == "enterFrame" then fake.frames[fn] = true end
  end
  function Runtime.removeEventListener(_, name, fn)
    if name == "enterFrame" then fake.frames[fn] = nil end
  end
  _G.system = {
    getTimer = function() return fake.now end,
    -- `custom/journey/web_access.lua` asks this before a local page loads. The fake is a stand-in for
    -- Corona, which always has `getInfo`; answering "iOS" keeps the Android branch out of these specs,
    -- where it is not the subject.
    getInfo = function(key)
      if key == "platformName" then return "iOS" end
      return nil
    end,
  }
  _G.timer = {
    performWithDelay = function(_, fn) if fn then fn() end return 0 end,
    cancel = function() end,
  }
  _G.native = {
    systemFontBold = "font",
    newWebView = function(cx, cy, w, h)
      local v = { x = cx, y = cy, width = w, height = h, listeners = {} }
      function v:request(path) self.requested = path end
      function v:play() end
      function v:pause() end
      function v:removeSelf() self.removed = true end
      return v
    end,
    newVideo = function(cx, cy, w, h)
      local v = {
        currentTime = 0, totalTime = 0, isPlaying = false, x = cx, y = cy,
        width = w, height = h, listeners = {}, seeks = {}, calls = { play = 0, pause = 0 },
      }
      function v:load(path) self.loaded = path end
      function v:play() self.isPlaying = true; self.calls.play = self.calls.play + 1 end
      function v:pause() self.isPlaying = false; self.calls.pause = self.calls.pause + 1 end
      function v:seek(t) self.currentTime = t; self.seeks[#self.seeks + 1] = t end
      function v:addEventListener(name, fn) self.listeners[name] = fn end
      function v:removeEventListener(name, fn)
        if self.listeners[name] == fn then self.listeners[name] = nil end
      end
      function v:removeSelf() self.removed = true end
      function v:dispatch(phase)
        local fn = self.listeners.video
        if fn then fn({ name = "video", phase = phase, target = self }) end
      end
      fake.videos[#fake.videos + 1] = v
      return v
    end,
  }

  -- the two modules viewer.lua requires that would otherwise need a device
  package.loaded["custom.journey.paths"] = {
    exists = function() return true end,
    join = function(...) return table.concat({ ... }, "/") end,
  }
  package.loaded["custom.journey"] = {
    index = function()
      return { downloads = { journey = { id = "journey", status = "complete" } } }
    end,
  }
  -- `ui` is the real module: it only reads display.* when called, so it is worth testing for real
  package.loaded["custom.journey.ui"] = nil
  package.loaded["custom.journey.viewer"] = nil
end

--- Tick every enterFrame listener once, one fake frame later.
local function tick(ms)
  fake.now = fake.now + (ms or 16)
  for fn in pairs(fake.frames) do fn({ time = fake.now }) end
end

local function round(value) return math.floor(value * 1000 + 0.5) / 1000 end

local function frameCount()
  local n = 0
  for _ in pairs(fake.frames) do n = n + 1 end
  return n
end

--- Open the movie page and return the viewer plus the native video object it made.
local function openVideo()
  reset()
  local viewer = require("custom.journey.viewer")
  viewer.open("journey", "video")
  local video = fake.videos[#fake.videos]
  return viewer, video
end

return {
  ["opening the movie page builds one transport and one enterFrame listener"] = function(t)
    local viewer = openVideo()
    t.ok(viewer.transportState(), "transport")
    t.eq(frameCount(), 1, "enterFrame listeners")
  end,

  ["the transport sits above the strip, inside the surface"] = function(t)
    reset()
    local viewer = require("custom.journey.viewer")
    local ui = require("custom.journey.ui")
    viewer.open("journey", "video")
    local _, surfaceY, surfaceW, surfaceH = ui.surface()
    local state = viewer.transportState()
    t.ok(state.duration == 0, "no duration before ready")
    local video = fake.videos[#fake.videos]
    -- the band is the bottom TRANSPORT_H (34) of the surface, and the movie is letterboxed above it
    t.eq(video.y, surfaceY + (surfaceH - 34) * 0.5, "movie centre is above the band")
    t.eq(surfaceW, 375, "surface width")
  end,

  ["ready supplies the duration; the bar follows the clock only between frames"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 120
    video:dispatch("ready")
    t.eq(viewer.transportState().duration, 120, "duration")

    video.currentTime = 30
    tick()
    t.eq(round(viewer.transportState().fraction), 0.25, "fraction")
    t.eq(viewer.transportState().time, "0:30 / 2:00", "readout")
  end,

  ["play/pause toggles from the current position"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 60
    video:dispatch("ready")
    t.eq(viewer.transportState().playing, true, "playing after open")
    t.eq(viewer.transportState().label, "PAUSE", "label")

    viewer.transportToggle()
    t.eq(video.calls.pause, 1, "pause called")
    t.eq(viewer.transportState().playing, false, "paused")
    t.eq(viewer.transportState().label, "PLAY", "label")

    video.currentTime = 20
    viewer.transportToggle()
    t.eq(video.isPlaying, true, "playing again")
    t.eq(video.currentTime, 20, "same position")
    t.eq(viewer.transportState().playing, true, "playing")
  end,

  ["dragging the seekbar seeks and the clock does not fight the finger"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 120
    video:dispatch("ready")

    viewer.transportSeek(0.5, true)
    t.eq(video.currentTime, 60, "seeked to half")
    t.eq(viewer.transportState().dragging, true, "dragging")

    -- the clip keeps running while the finger is down; the knob must not move with it
    video.currentTime = 100
    tick()
    t.eq(round(viewer.transportState().fraction), 0.5, "knob held by the finger")

    viewer.transportSeek(0.5, false)
    t.eq(viewer.transportState().dragging, false, "drag over")
    t.eq(viewer.transportState().playing, true, "resumed")
  end,

  ["a scrub that lands on the end is the end of the clip"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 120
    video:dispatch("ready")
    viewer.transportSeek(1, true)
    viewer.transportSeek(1, false)
    t.eq(viewer.transportState().ended, true, "ended")
    t.eq(viewer.transportState().playing, false, "not playing")
    t.eq(video.isPlaying, false, "paused")
    t.eq(round(viewer.transportState().fraction), 1, "at 100%")
  end,

  ["a surface that comes back already finished offers a replay, not a dead play button"] = function(t)
    reset()
    local viewer = require("custom.journey.viewer")
    viewer.open("journey", "html")
    viewer.show("video")
    local video = fake.videos[#fake.videos]
    -- the clip is at its end before the transport is ever built (the video object outlives STORY)
    video.totalTime = 60
    video.currentTime = 60
    viewer.show("html")
    viewer.show("video")
    t.eq(viewer.transportState().label, "REPLAY", "label")
    t.eq(round(viewer.transportState().fraction), 1, "fraction")
    t.eq(viewer.transportState().playing, false, "playing")

    viewer.transportToggle()
    t.eq(video.currentTime, 0, "rewound")
    t.eq(video.isPlaying, true, "playing again")
  end,

  ["the end leaves the bar at 100% and offers a replay"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 2
    video:dispatch("ready")
    video.currentTime = 2
    video:dispatch("ended")
    t.eq(round(viewer.transportState().fraction), 1, "fraction")
    t.eq(viewer.transportState().label, "REPLAY", "label")
    t.eq(viewer.transportState().playing, false, "playing")

    viewer.transportToggle()
    t.eq(video.currentTime, 0, "rewound")
    t.eq(video.isPlaying, true, "playing again")
    t.eq(viewer.transportState().ended, false, "no longer ended")
  end,

  ["switching to the HTML page parks the movie and takes the transport with it"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 60
    video:dispatch("ready")

    viewer.show("html")
    t.is_nil(viewer.transportState(), "transport")
    t.eq(frameCount(), 0, "enterFrame listeners")
    t.eq(video.isPlaying, false, "movie paused")
    t.eq(video.listeners.video, nil, "video listener removed")

    viewer.show("video")
    t.ok(viewer.transportState(), "transport back")
    t.eq(frameCount(), 1, "one listener, not two")
    t.eq(video.isPlaying, true, "movie resumed")
  end,

  ["rotation rebuilds the transport without leaking a listener"] = function(t)
    local viewer = openVideo()
    local first = fake.videos[#fake.videos]
    viewer.onOrientation()
    t.eq(#fake.videos, 2, "a new movie was created")
    t.ok(first.removed, "old movie destroyed")
    t.eq(frameCount(), 1, "enterFrame listeners")
    t.ok(viewer.transportState(), "transport")
  end,

  ["closing the viewer leaves no transport, no listener and no video listener"] = function(t)
    local viewer, video = openVideo()
    video.totalTime = 60
    video:dispatch("ready")
    viewer.close()
    t.is_nil(viewer.transportState(), "transport")
    t.eq(frameCount(), 0, "enterFrame listeners")
    t.eq(video.listeners.video, nil, "video listener")
    t.ok(video.removed, "movie removed")
  end,
}
