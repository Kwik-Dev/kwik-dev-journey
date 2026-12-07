-- custom/journey/layers.lua — which journey the `latest` page is showing, and how it is bound.
--
-- The page's two native layers are fed from the app bundle by default. When a downloaded journey
-- should be shown instead, this module puts the Application Support path on those two layer
-- instances only (design §6.4); `native_dir.install()` is what makes that override survive the
-- class's own create.
--
-- Resolution order (R-20): the catalog's `latest` if it is complete on disk → the newest complete
-- download (so a deleted latest does not look like a downgrade) → the embedded baseline.

local catalog = require("custom.journey.catalog")
local bundled = require("custom.journey.bundled_media")

local M = {}

--- @param index table|nil
--- @return { kind = "downloaded"|"embedded", id, baseDir, dirPrefix, html, mp4, how }
function M.source(index)
  if not index then
    local ok, journey = pcall(require, "custom.journey")
    index = ok and journey.index() or nil
  end
  if not index then return { kind = "embedded" } end

  local latest = catalog.latestId(index)
  local record = latest and index.downloads[latest]
  local chosen, how

  if record and record.status == "complete" then
    chosen, how = latest, "latest"
  else
    local newest = catalog.newestComplete(index)
    if newest and newest ~= latest then
      chosen, how = newest, "newest_complete"
    end
  end

  if not chosen then return { kind = "embedded" } end

  local entry = catalog.find(index, chosen)
  -- A journey is normally a recording: an HTML report *and* an MP4 of the same session. The daily
  -- journals (Scripts/journey_daily.py) are HTML only — real commits, no video was ever recorded —
  -- so the slots have to follow the catalog rather than assume both roles exist.
  local hasVideo = not not (entry and entry.files and entry.files.mp4)
  local hasHtml = not not (entry and entry.files and entry.files.html)
  return {
    kind = "downloaded",
    id = chosen,
    title = entry and entry.title or chosen,
    baseDir = system.ApplicationSupportDirectory,
    dirPrefix = "journeys/" .. chosen .. "/",
    html = hasHtml and "journey.html" or nil,
    mp4 = hasVideo and "journey.mp4" or nil,
    hasVideo = hasVideo,
    hasHtml = hasHtml,
    how = how,
  }
end

--- True when the page should show the movie slot at all.
local function showsVideo()
  local ok, journey = pcall(require, "custom.journey")
  if not ok or not journey.index() then return true end
  local src = M.source(journey.index())
  return src.kind ~= "downloaded" or src.hasVideo ~= false
end

--- Where the two slots go, in CONTENT coordinates.
---
--- The authored placeholders are 215x121 — about a third of the plate each, which is too small to
--- tell a report from a movie at a glance. A native view cannot be resized after create (there is no
--- `resize`, KNOWN-ISSUES §19), so the size has to be on `layerProps` BEFORE the scene builds it,
--- which is what `slotLayout()` writes and what this module then reports to the page chrome.
local function contentMetrics()
  -- the safe area: slots must not start under a notch either
  local _, _, w, h = require("custom.journey.ui").content()
  return w, h
end

function M.slotRects()
  local w, h = contentMetrics()
  local margin, gap = 12, 16
  local rects = M._slotRects(w, h, margin, gap)
  if showsVideo() then return rects end
  -- no movie: one slot, filling both. The native view cannot be resized after create, so the
  -- decision has to be made here, before the scene builds the layers.
  local top = math.min(rects.video.y, rects.web.y)
  local bottom = math.max(rects.video.y + rects.video.h, rects.web.y + rects.web.h)
  local left = math.min(rects.video.x, rects.web.x)
  local right = math.max(rects.video.x + rects.video.w, rects.web.x + rects.web.w)
  return {
    layout = rects.layout,
    video = nil,
    web = { x = left, y = top, w = right - left, h = bottom - top,
            cx = (left + right) * 0.5, cy = (top + bottom) * 0.5, labelY = top - 12 },
  }
end

function M._slotRects(w, h, margin, gap)

  -- Landscape: side by side. Stacking a 16:9 movie and a report in 375 pt of height gives each of them
  -- ~147 pt and the report ends up 780 pt wide — five to one, which is not a page, it is a strip.
  -- Side by side, the movie keeps its shape on the left and the report takes the rest.
  if w > h * 1.05 then
    local total = w - margin * 2 - gap
    local sh = math.min(math.floor(total * 0.42 * 9 / 16), h - 2 * margin - 60)
    local vw = math.floor(sh * 16 / 9)
    local sw = total - vw
    -- the shared header (set bar + title) owns the top ~60 pt of the plate
    local top = math.max(margin + 34 + 26, (h - sh) * 0.5 + 26)
    return {
      layout = "side",
      video = { x = margin, y = top, w = vw, h = sh, cx = margin + vw * 0.5, cy = top + sh * 0.5,
                labelY = top - 12 },
      web = { x = margin + vw + gap, y = top, w = sw, h = sh,
              cx = margin + vw + gap + sw * 0.5, cy = top + sh * 0.5, labelY = top + sh + 26 },
    }
  end

  -- Portrait: stacked inside the page's 480x320 design band.
  local sw = w - 24                       -- the widest a slot may be
  local sh = math.min(math.floor(sw * 0.42), 147)
  local artTop = (h - 320) * 0.5
  local total = sh * 2 + gap
  local top = artTop + math.max(0, (320 - total) * 0.5)
  local vw = math.floor(sh * 16 / 9)
  local webTop = top + sh + gap
  return {
    layout = "stack",
    video = { x = (w - vw) * 0.5, y = top, w = vw, h = sh, cx = w * 0.5, cy = top + sh * 0.5,
              labelY = top - 12 },
    web = { x = (w - sw) * 0.5, y = webTop, w = sw, h = sh, cx = w * 0.5, cy = webTop + sh * 0.5,
            labelY = webTop + sh + 26 },
  }
end

--- The rects an AUTHORED page declares, in content coordinates — same shape as slotRects() so the
--- chrome does not care which page it is drawing on. `layer_web` adds half its size to the placeholder
--- centre (its own centre correction), so the view's centre is not the placeholder's.
function M.authoredRects(book, page)
  local _, h = contentMetrics()
  local ox = (display.contentWidth - 480) * 0.5
  local oy = ((display.actualContentHeight or display.contentHeight) - 320) * 0.5
  local out = { layout = "side" }
  local slots = {
    { key = "video", name = "video_placeholder", centre = false },
    { key = "web", name = "web_placeholder", centre = true },
  }
  for _, slot in ipairs(slots) do
    local ok, layout = pcall(require, "App." .. book .. ".components." .. page
      .. ".layers." .. slot.name)
    if ok and type(layout) == "table" and layout.layerProps then
      local props = layout.layerProps
      local cx = props.x * 0.25 + ox
      local cy = props.y * 0.25 + oy
      if slot.centre then cx, cy = cx + props.width * 0.5, cy + props.height * 0.5 end
      local x, y = cx - props.width * 0.5, cy - props.height * 0.5
      local label = y - 12                       -- both captions sit above their slot, on one line
      -- both chips live under their slot, at its outer corner: the movie's bottom-left, the report's
      -- bottom-right. On the caption line they landed in the middle of the page, over the sentence.
      local chipY = y + props.height + 16
      local chip = slot.key == "video"
        and { x = x + 33, y = chipY }
        or { x = x + props.width - 33, y = chipY }
      out[slot.key] = { x = x, y = y, w = props.width, h = props.height, cx = cx, cy = cy,
        labelY = label, chip = chip }
    end
  end
  return out
end

--- Write the slot geometry onto the authored layers, in the units each class reads.
---
--- Both classes position themselves from the placeholder's `localToContent(0, 0)` — which is its
--- CENTRE because the placeholder has anchor 0.5 — but `layer_web` adds another half width/height on
--- top (its own centre correction), so the web placeholder has to be authored half a slot up and to
--- the left of where the view should land.
function M.slotLayout(book, page)
  -- an authored landscape page carries fixed layerProps; overwriting them with the derived portrait
  -- numbers is exactly the bug this page exists to avoid
  if tostring(page):match("_landscape$") then return end
  local okLayout, videoLayout = pcall(require, "App." .. book .. ".components." .. page
    .. ".layers.video_placeholder")
  local okWeb, webLayout = pcall(require, "App." .. book .. ".components." .. page
    .. ".layers.web_placeholder")
  if not (okLayout and okWeb) then return end
  -- the design band is centred in the FULL content area by the layer classes themselves, so the
  -- layerProps written here have to use that same origin — the safe metrics decide WHERE the slot
  -- goes, the full content decides how a content coordinate is written as a page coordinate
  local ox = (display.contentWidth - 480) * 0.5
  local oy = ((display.actualContentHeight or display.contentHeight) - 320) * 0.5
  local rects = M.slotRects()

  local video = rects.video
  if video then
    local props = videoLayout.layerProps
    props.width, props.height = video.w, video.h
    props.x, props.y = (video.cx - ox) / 0.25, (video.cy - oy) / 0.25
  end

  local web = rects.web
  local wprops = webLayout.layerProps
  wprops.width, wprops.height = web.w, web.h
  wprops.x = (web.cx - web.w * 0.5 - ox) / 0.25
  wprops.y = (web.cy - web.h * 0.5 - oy) / 0.25
end

-- ------------------------------------------------------------------ re-binding in place

-- The authored defaults, captured BEFORE `bind()` mutates `properties` — the only way back to the
-- embedded baseline without rebuilding the page (a same-page rebuild dies, KNOWN-ISSUES §23).
local originals = {}

local function layerModule(book, page, name)
  local ok, mod = pcall(require, "App." .. book .. ".components." .. page .. ".layers." .. name)
  if ok and type(mod) == "table" and type(mod.properties) == "table" then return mod end
  return nil
end

local function capture(book, page)
  for _, name in ipairs({ "web_placeholder_web", "video_placeholder_video" }) do
    local mod = layerModule(book, page, name)
    local key = book .. "/" .. page .. "/" .. name
    if mod and not originals[key] then
      local props = mod.properties
      originals[key] = { url = props.url, baseDir = props.baseDir, dirPrefix = props.dirPrefix,
                         isLocal = props.isLocal }
    end
  end
end

--- Point the live native views at another journey WITHOUT rebuilding the page (the header's set and
--- language switches, issue #5/#6). The page keeps owning create/destroy; this is a `request`/`load`
--- on the objects the layers already made, plus the same `properties` write `bind()` does.
--- @return the new layer source, so the caller can repaint its chrome
function M.rebind(book, page, UI)
  local journey = require("custom.journey")
  capture(book, page)
  -- stage the embedded movie/report once per process, before the two targets are computed
  bundled.ensure(journey.log)
  local web = layerModule(book, page, "web_placeholder_web")
  local video = layerModule(book, page, "video_placeholder_video")
  local src = M.source(journey.index())
  if not (web and video and UI and UI.props) then
    journey.log("rebind: no layer classes for %s/%s", tostring(book), tostring(page))
    return src
  end
  local function key(name) return book .. "/" .. page .. "/" .. name end

  local function target(original, slot)
    if src.kind == "downloaded" then
      return { isLocal = true, url = slot == "web" and src.html or src.mp4,
               baseDir = src.baseDir, dirPrefix = src.dirPrefix }
    end
    -- the embedded pair may have been staged out of the bundle (Android cannot read .mp4/.html from
    -- it — bundled_media.lua). Same `url`, and the slot's own writable base in front of it: the movie
    -- goes to Application Support, the report to Documents, because the Android WebView refuses
    -- app-private `app_support` paths (`net::ERR_ACCESS_DENIED`).
    local placed = bundled.placement(slot)
    if placed then
      return { isLocal = original.isLocal, url = original.url,
               baseDir = placed.baseDir, dirPrefix = placed.dirPrefix }
    end
    return { isLocal = original.isLocal, url = original.url, baseDir = original.baseDir,
             dirPrefix = original.dirPrefix }
  end

  local webTarget = target(originals[key("web_placeholder_web")], "web")
  local videoTarget = target(originals[key("video_placeholder_video")], "video")
  for field, value in pairs(webTarget) do web.properties[field] = value end
  for field, value in pairs(videoTarget) do video.properties[field] = value end

  if web.obj then
    local ok, err = pcall(function()
      if src.kind == "downloaded" then
        -- the live object needs the same prefix `native_dir` swaps in for a fresh create
        web.obj:request((src.dirPrefix or "") .. src.html, src.baseDir)
      else
        -- `dirPrefix`/`baseDir` are filled in when the embedded pair was staged (bundled_media.lua)
        web.obj:request((webTarget.dirPrefix or UI.props.wwwDir or "") .. webTarget.url,
          webTarget.baseDir or UI.props.systemDir)
      end
    end)
    if not ok then journey.log("rebind web failed: %s", tostring(err)) end
  end
  if video.obj then
    -- an HTML-only journey keeps whatever object the page built and hides it: `layer_video` has no
    -- "unload", and calling load() on the missing file is the error this whole branch avoids
    local ok, err = pcall(function()
      if src.kind == "downloaded" and not src.mp4 then
        video.obj:pause()
        video.obj.isVisible = false
      else
        video.obj.isVisible = true
        if src.kind == "downloaded" then
          video.obj:load((src.dirPrefix or "") .. src.mp4, src.baseDir)
        else
          -- `dirPrefix`/`baseDir` are filled in when the embedded pair was staged (bundled_media.lua)
          video.obj:load((videoTarget.dirPrefix or UI.props.assetDir or "") .. videoTarget.url,
            videoTarget.baseDir or UI.props.systemDir)
        end
        video.obj:play()
      end
    end)
    if not ok then journey.log("rebind video failed: %s", tostring(err)) end
  end

  journey.log("rebind page=%s source=%s id=%s", tostring(page), tostring(src.kind),
    tostring(src.id or "-"))
  return src
end

--- Bind the latest page's `web` and `video` layers to `src`. Called from the page prelude, so it
--- runs before the scene instantiates the classes.
--- The rects the chrome should draw against: authored for a landscape page, derived otherwise.
function M.currentRects(book, page)
  if tostring(page):match("_landscape$") then
    return M.authoredRects(book, page)
  end
  return M.slotRects()
end

--- Put the staged embedded copy in front of a page's two slots.
--
-- `native_dir.install()` wraps both classes so a `baseDir`/`dirPrefix` pair on the *properties* is
-- what a fresh `create` resolves through. Only the slots that were staged are touched; on iOS, in the
-- Simulator before `Scripts/device_build.sh twins`, and on a fresh clone nothing here fires.
local function stageLayers(book, page)
  for _, spec in ipairs({ { name = "web_placeholder_web", slot = "web" },
                          { name = "video_placeholder_video", slot = "video" } }) do
    local placed = bundled.placement(spec.slot)
    if placed then
      local mod = layerModule(book, page, spec.name)
      if mod and mod.properties then
        mod.properties.baseDir = placed.baseDir
        mod.properties.dirPrefix = placed.dirPrefix
      end
    end
  end
end

function M.bind(book, page)
  local journey = require("custom.journey")
  capture(book, page)
  -- the page's first `create` is driven by these properties, so the staging has to have happened
  bundled.ensure(journey.log)
  stageLayers(book, page)
  -- size and place the slots before the scene builds them (a native view cannot be resized later)
  local okLayout, layoutErr = pcall(function() M.slotLayout(book, page) end)
  if not okLayout then journey.log("latest slot layout failed: %s", tostring(layoutErr)) end
  local src = M.source(journey.index())
  if src.kind ~= "downloaded" then
    journey.log("latest source=embedded")
    return src
  end

  local ok, err = pcall(function()
    local web = require("App." .. book .. ".components." .. page .. ".layers.web_placeholder_web")
    web.properties.isLocal, web.properties.url = true, src.html
    web.properties.baseDir, web.properties.dirPrefix = src.baseDir, src.dirPrefix

    local video = require("App." .. book .. ".components." .. page .. ".layers.video_placeholder_video")
    -- `layer_video` refuses a missing file by logging "ERROR: video file not found" and returning,
    -- which would fail the page-error gate for a journey that legitimately has no movie. Skipping
    -- its `create` is the only lever here: the layer is exporter output, not ours to edit.
    if not video.__htmlOnlyGuard then
      local create = video.create
      video.create = function(self, sceneUI)
        if video.__htmlOnly then return end
        return create(self, sceneUI)
      end
      video.__htmlOnlyGuard = true
    end
    video.__htmlOnly = not src.mp4
    if src.mp4 then
      video.properties.isLocal, video.properties.url = true, src.mp4
      video.properties.baseDir, video.properties.dirPrefix = src.baseDir, src.dirPrefix
    end
  end)
  if not ok then
    journey.log("latest bind failed: %s", tostring(err))
    return { kind = "embedded" }
  end

  journey.log("latest source=downloaded id=%s how=%s", tostring(src.id), tostring(src.how))
  return src
end

--- True when the catalog advertises something newer than what the page is bound to (T-4.3).
function M.pendingNewer(index, bound)
  if not index then return false end
  local latest = catalog.latestId(index)
  if not latest then return false end
  if not bound or bound.kind ~= "downloaded" then return true end
  return bound.id ~= latest
end

return M
