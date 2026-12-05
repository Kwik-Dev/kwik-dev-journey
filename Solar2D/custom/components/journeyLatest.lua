-- custom/components/journeyLatest.lua — what sits on the `latest` page around the two native slots
-- (T-4.3): the ARCHIVE chip, the "a newer journey is ready" affordance, and nothing else.
--
-- It is a *common* component (registered in main.lua) rather than a page component, because page
-- files are exporter output and may only carry a prelude line (AD-1).

local ui = require("custom.journey.ui")
local header = require("custom.journey.header")

local M = {}

local group = nil

local function log(fmt, ...)
  print("[journey] latest-ui " .. string.format(fmt, ...))
end

local function gotoPage(name, effect)
  local ok, action = pcall(require, "kwiksher.kwik.commands.kwik.pageAction")
  log("gotoPage %s -> ok=%s", tostring(name), tostring(ok))
  if ok and action and action.gotoPage then
    local called, err = pcall(function() action:gotoPage(name, effect or "slideLeft", 0, 0.3) end)
    log("gotoPage %s called=%s err=%s", tostring(name), tostring(called), tostring(err))
    return called
  end
  log("cannot navigate to %s: %s", tostring(name), tostring(action))
  return false
end

function M.gotoPage(name, effect) return gotoPage(name, effect) end

local state_visible = false
local nav_done = false
local currentPage = "latest"   -- the page the chrome is drawn for: `latest` or `latest_landscape`
local state_UI = nil           -- kept for layers.rebind: the header can reseat the native views

local function fitPageBackground(UI)
  local bg = UI and UI.sceneGroup and UI.sceneGroup.bg
  if not bg then return end
  local w, h, x, y = ui.viewport()
  bg.width, bg.height = w, h
  bg.x, bg.y = x + w * 0.5, y + h * 0.5
  bg:setFillColor(0.976, 0.965, 0.945, 1)
  -- the exported page bakes a debug label with the page's name at the top; in landscape it is not
  -- under the notch, so hide it (the page file itself is exporter output, never edited)
  local scene = UI.sceneGroup
  for index = 1, (scene.numChildren or 0) do
    local child = scene[index]
    if child and child.text and tostring(child.text) == tostring(UI.page)
      and math.abs(child.y or 0) < 40 then
      child.isVisible = false
    end
  end
end

--- A popover goes over the page, but a native view draws above every Corona object: hide both
--- surfaces while one is up, and only ever show them while this page is the visible one (a
--- `didHide` must leave them hidden, or they leak onto the archive).
local function setNativeVisible(visible)
  local okEnv, env = pcall(require, "env")
  if not okEnv then return end
  for _, name in ipairs({ "web_placeholder_web", "video_placeholder_video" }) do
    local ok, mod = pcall(require, "App." .. env.book .. ".components." .. currentPage .. ".layers."
      .. name)
    if ok and type(mod) == "table" and mod.obj then
      local applied, err = pcall(function() mod.obj.isVisible = visible end)
      if not applied then log("native %s visible=%s failed: %s", name, tostring(visible),
        tostring(err)) end
    end
  end
end

--- One glyph per surface kind: a play triangle for the movie, a page with three rules for the report.
--- Drawn as vectors rather than shipped as images so a colour change costs nothing.
local function glyph(parent, kind, x, y, size, tint)
  local g = display.newGroup()
  parent:insert(g)
  g.x, g.y = x, y
  local frame = display.newRoundedRect(g, 0, 0, size, size, math.max(2, size * 0.18))
  frame:setFillColor(tint[1], tint[2], tint[3], 0.9)
  if kind == "video" then
    local half = size * 0.22
    local triangle = display.newPolygon(g, size * 0.06, 0, { -half, -half, -half, half, half * 1.3, 0 })
    triangle:setFillColor(1, 1, 1, 0.95)
  else
    local ink = { 1, 1, 1, 0.95 }
    for i = 0, 2 do
      local line = display.newRoundedRect(g, 0, -size * 0.18 + i * size * 0.18,
        size * (0.52 - i * 0.06), math.max(1.5, size * 0.08), 1)
      line:setFillColor(unpack(ink))
    end
  end
  return g
end

--- A caption above each slot: which surface it is, how big the file is, how long it runs. Without
--- this the two native views are 215x121 and nothing on screen says which one is the movie.
local function buildSlotLabels()
  local journey = require("custom.journey")
  local layers = require("custom.journey.layers")
  local format = require("custom.journey.format")
  local catalog = require("custom.journey.catalog")
  local index = journey.index()
  local src = layers.source(index)
  local rects = layers.currentRects(require("env").book, currentPage)
  local tint = { 0.16, 0.19, 0.24 }

  local function row(kind, rect, text)
    -- rect.labelY comes from layers.slotRects() so the caption and the FULL chip share a line that
    -- is outside the native rect (a native view hides anything under it)
    local label = display.newText{ parent = group, text = text, x = rect.x + 26, y = rect.labelY,
      font = native.systemFontBold, fontSize = 10 }
    label.anchorX, label.anchorY = 0, 1
    label:setFillColor(0.30, 0.33, 0.38)
    glyph(group, kind, rect.x + 10, rect.labelY - 8, 14, tint)
  end

  -- sizes come from the catalog entry, not from `record.entry`: a record adopted from index.json at
  -- boot has no `entry` attached, so the captions read "0 B" after every relaunch
  local catalogEntry = index and catalog.find(index, src.id)
  local mp4 = (catalogEntry and catalogEntry.files and catalogEntry.files.mp4) or {}
  local html = (catalogEntry and catalogEntry.files and catalogEntry.files.html) or {}
  local duration = catalogEntry and catalogEntry.durationSec
  local minutes = duration and string.format("%d:%02d", math.floor(duration / 60), duration % 60)

  if rects.video then
    row("video", rects.video, string.format("VIDEO · %s%s", format.bytes(mp4.bytes or 0),
      minutes and (" · " .. minutes) or ""))
  end
  row("web", rects.web, string.format("WEB · journey.html · %s", format.bytes(html.bytes or 0)))
end

--- The title and the one-sentence description, from the catalog entry — the same fields the archive
--- row reads. They fill the space above the movie and below the report, which the slots left empty.
local function buildHeadline()
  local journey = require("custom.journey")
  local layers = require("custom.journey.layers")
  local catalog = require("custom.journey.catalog")
  local cw = display.actualContentWidth or display.contentWidth
  local index = journey.index()
  local src = layers.source(index)
  local entry = catalog.find(index, src.id)
  local rects = layers.currentRects(require("env").book, currentPage)

  local side = rects.layout == "side"
  local title = entry and entry.title or "Journey"
  -- the video slot is absent on an HTML-only journey, so the anchor is whichever slot is on top
  local topLabel = (rects.video or rects.web).labelY
  -- side by side the captions share the top line, so title and sentence stack above them instead of
  -- spreading to the bottom
  local headline = display.newText{ parent = group, text = title, x = cw * 0.5,
    y = side and (topLabel - 50) or (topLabel - 34),
    width = cw - 48, font = native.systemFontBold, fontSize = 16, align = "center" }
  headline:setFillColor(0.12, 0.13, 0.15)

  local description = entry and entry.description or nil
  if description and description ~= "" then
    -- under the report in both layouts: the landscape slot is shorter, so its label sits closer and
    -- the sentence still clears the strip (262.5 + 20 + 16 = 298, strip top 333 at 812x375)
    local body = display.newText{ parent = group, text = description, x = cw * 0.5,
      y = side and (rects.video.labelY - 32) or (rects.web.labelY + 16),
      width = cw - 56, font = native.systemFont, fontSize = 10, align = "center" }
    body.anchorY = 0
    body:setFillColor(0.42, 0.45, 0.50)
  end
end

local function build(UI)
  local journey = require("custom.journey")
  local layers = require("custom.journey.layers")
  local x, y, w, h = ui.plate()
  pcall(fitPageBackground, UI)

  if group then group:removeSelf() end
  group = display.newGroup()

  -- the way into the archive: inside the plate, above the strip the native views do not cover
  local archive = ui.chip{ x = x + 46, y = ui.stripCentreY(), width = 92,
    label = "ARCHIVE", fill = { 0.12, 0.12, 0.14, 0.92 },
    onTap = function()
      log("ARCHIVE tapped at %.0f,%.0f", x + 46, ui.stripCentreY())
      gotoPage("archive", "slideLeft")
    end }
  group:insert(archive)
  archive:addEventListener("tap", function()
    log("ARCHIVE tapped (group listener)")
    gotoPage("archive", "slideLeft")
  end)

  buildHeadline()
  buildSlotLabels()

  -- the bound source, in one line, so a support screenshot says which set and language is on screen
  local src = layers.source(journey.index())
  local catalog = require("custom.journey.catalog")
  local entry = catalog.find(journey.index(), src.id)
  local label = display.newText{ parent = group,
    text = (src.kind == "downloaded")
      and ("DOWNLOADED · " .. tostring(entry and entry.setTitle or entry and entry.set or "")
        .. " · " .. tostring(entry and entry.date or src.id) .. " ("
        .. catalog.lang(journey.index()) .. ")")
      or "EMBEDDED",
    x = x + w - 12, y = ui.stripCentreY(), font = native.systemFont, fontSize = 10 }
  label.anchorX = 1
  label:setFillColor(0.42, 0.42, 0.45)

  -- the shared header (sets + language): the same band the archive shows, so switching a set or a
  -- language here re-seats the two native layers instead of forcing a trip through the archive
  if journey.index() then
    local transfer = journey.transfer and journey.transfer() or {}
    header.render{
      parent = group,
      locked = transfer.busy == true or transfer.paused == true,
      onModal = function(open)
        local visible = (not open) and state_visible == true
        log("modal open=%s — native surfaces visible=%s", tostring(open), tostring(visible))
        setNativeVisible(visible)
      end,
      onChange = function(kind, value)
        log("header %s -> %s; rebinding in place", tostring(kind), tostring(value))
        require("custom.journey.layers").rebind(require("env").book, currentPage, state_UI)
        timer.performWithDelay(50, function()
          M:didShow({ page = currentPage })
        end)
      end,
    }
  end

  -- scripted evidence runs: open the header's popovers without a tap (no synthetic taps, §19)
  local autoHeader = rawget(require("env"), "journeyAutoHeader")
  if autoHeader == "settings" then
    timer.performWithDelay(1200, function()
      log("auto: header settings")
      header.settings()
    end)
  elseif autoHeader == "lang" then
    timer.performWithDelay(1200, function()
      log("auto: header language")
      header.language()
    end)
  end

  log("built page=%s source=%s", tostring(UI.page), tostring(src.kind))

  -- Scripted evidence run: the Simulator does not deliver synthetic clicks to Corona objects, so a
  -- gate that needs a page transition asks for it here. `env.journeyAutoNav = "archive"` is a
  -- development-only switch and never set in a build.
  local env = require("env")
  if rawget(env, "journeyAutoNav") == "archive" and not nav_done then
    nav_done = true   -- one shot: the archive navigates back, and a loop makes the log unreadable
    timer.performWithDelay(6000, function()
      log("auto-nav latest -> archive")
      gotoPage("archive", "slideLeft")
    end)
  end
end

function M:didShow(UI)
  if UI.page ~= "latest" and UI.page ~= "latest_landscape" then
    if group then group:removeSelf() group = nil end
    return
  end
  state_visible = true
  currentPage = UI.page
  state_UI = UI
  -- `didShow` runs before the scene group is usable for natives and the chips; one frame is enough
  timer.performWithDelay(50, function()
    local ok, err = pcall(build, UI)
    if not ok then log("build failed: %s", tostring(err)) end
  end)
end

function M:didHide()
  state_visible = false
  header.reset()   -- runs onModal(false), which now leaves the surfaces hidden
  require("custom.journey.viewer").close()   -- UI ref §4.0: no surface outlives its page
  if group then group:removeSelf() group = nil end
end

--- Rotation: the plate moves, so the chips are rebuilt from the new measurements (T-5.1).
function M:onOrientation()
  if state_visible then
    timer.performWithDelay(150, function() M:didShow({ page = "latest" }) end)
  end
end

function M:destroy() M:didHide() end

return M
