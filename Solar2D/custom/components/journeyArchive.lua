-- custom/components/journeyArchive.lua — the paid archive: grid, lock state, paywall (design §7).
--
-- Subscribes to `rows$` once and repaints from it: a download's progress moving must not rebuild the
-- page, and an unlock must repaint in place (T-5.1, T-5.5). Four cards per page rather than a
-- scrollView — the plate is 370 px tall, the strip is 34, and a pager with two chips is honest about
-- what fits; the row model is the same either way.
--
-- Common component (registered in main.lua): page files are exporter output (AD-1).

local ui = require("custom.journey.ui")
local format = require("custom.journey.format")
local paths = require("custom.journey.paths")

local M = {}

local ROWS_PER_PAGE = 4
local ROW_H = 62

local state = { group = nil, rows = nil, page = 1, unsubscribe = nil, modal = nil, UI = nil }

local function log(fmt, ...)
  print("[journey] archive-ui " .. string.format(fmt, ...))
end

local function journey() return require("custom.journey") end

local function gotoPage(name, effect)
  local ok, action = pcall(require, "kwiksher.kwik.commands.kwik.pageAction")
  if ok and action and action.gotoPage then
    action:gotoPage(name, effect or "slideRight", 0, 0.3)
    return true
  end
  log("cannot navigate to %s", tostring(name))
  return false
end

-- ------------------------------------------------------------------ modals

local function closeModal()
  if state.modal then state.modal:removeSelf() state.modal = nil end
  if state.langMenu then state.langMenu:removeSelf() state.langMenu = nil end
end

local function modal(title, body, actions)
  closeModal()
  local x, y, w, h = ui.plate()
  local group = display.newGroup()
  local shade = display.newRect(group, x + w * 0.5, y + h * 0.5, w, h)
  shade:setFillColor(0, 0, 0, 0.55)
  local cardH = 120 + #actions * 30
  local card = display.newRoundedRect(group, x + w * 0.5, y + h * 0.5, w - 80, cardH, 10)
  card:setFillColor(0.98, 0.97, 0.95, 1)

  local heading = display.newText{ parent = group, text = title, x = x + w * 0.5,
    y = y + h * 0.5 - cardH * 0.5 + 24, font = native.systemFontBold, fontSize = 15 }
  heading:setFillColor(0.1, 0.1, 0.12)

  local text = display.newText{ parent = group, text = body, x = x + w * 0.5,
    y = y + h * 0.5 - cardH * 0.5 + 52, width = w - 140, font = native.systemFont, fontSize = 12 }
  text:setFillColor(0.3, 0.3, 0.33)

  for index, action in ipairs(actions) do
    local chip = ui.chip{ x = x + w * 0.5, y = y + h * 0.5 - cardH * 0.5 + 86 + (index - 1) * 30,
      width = w - 120, height = 24, label = action.label,
      fill = action.primary and { 0.15, 0.4, 0.85, 0.95 } or { 0.35, 0.35, 0.38, 0.9 },
      onTap = function()
        closeModal()
        action.onTap()
      end }
    group:insert(chip)
  end

  state.modal = group
end

-- ------------------------------------------------------------------ actions

local function paywall()
  local gate = journey().entitlement()
  gate:price(function(price)
    local text = price and ("Unlock every past journey · " .. tostring(price))
      or "Unlock every past journey"
    modal("JOURNEY ARCHIVE", text, {
      { label = "UNLOCK", primary = true, onTap = function()
          gate:purchase(function(active, reason)
            log("purchase active=%s reason=%s", tostring(active), tostring(reason))
            M.refresh()
          end)
        end },
      { label = "RESTORE PURCHASES", onTap = function()
          gate:restore(function(active, reason)
            log("restore active=%s reason=%s", tostring(active), tostring(reason))
            M.refresh()
          end)
        end },
      { label = "NOT NOW", onTap = function() end },
    })
  end)
end

local function confirmDownload(row)
  if row.bytes and row.bytes > journey().config().limits.confirmBytes then
    modal("DOWNLOAD", format.bytes(row.bytes) .. " over the network. Continue?", {
      { label = "DOWNLOAD", primary = true, onTap = function()
          journey().download(row.id, function(ok, note) log("download %s ok=%s %s", row.id,
            tostring(ok), tostring(note)) end)
        end },
      { label = "CANCEL", onTap = function() end },
    })
    return
  end
  journey().download(row.id, function(ok, note)
    log("download %s ok=%s %s", row.id, tostring(ok), tostring(note))
  end)
end

local function confirmDelete(row)
  modal("DELETE", "Remove \"" .. row.title .. "\" from this device?", {
    { label = "DELETE", primary = true, onTap = function()
        journey().delete(row.id, function() M.refresh() end)
      end },
    { label = "KEEP", onTap = function() end },
  })
end

local function onTap(row)
  if row.state == "locked" then return paywall() end
  if row.state == "complete" then
    local ok, err = require("custom.journey.viewer").open(row.id, "html")
    if not ok then log("viewer refused %s: %s", row.id, tostring(err)) end
    return
  end
  if row.state == "downloading" or row.state == "queued" then
    return log("already %s", row.state)
  end
  return confirmDownload(row)   -- available, failed (retry), stale (update)
end

-- ------------------------------------------------------------------ rendering

local function rowColour(row)
  if row.state == "locked" then return 0.35, 0.35, 0.38 end
  if row.state == "failed" then return 0.75, 0.2, 0.2 end
  if row.state == "complete" then return 0.1, 0.55, 0.3 end
  if row.state == "stale" then return 0.85, 0.55, 0.1 end
  return 0.15, 0.4, 0.85
end

local function badgeText(row)
  if row.state == "locked" then return "LOCKED" end
  if row.state == "complete" then return "OPEN" end
  if row.state == "downloading" then return format.percent(row.progress) end
  if row.state == "queued" then return "QUEUED" end
  if row.state == "failed" then return "RETRY" end
  if row.state == "stale" then return "UPDATE" end
  return "DOWNLOAD"
end

local function renderRows()
  local x, y, w, h = ui.plate()
  local rows = state.rows or {}
  local listTop = y + 62

  if #rows == 0 then
    local empty = display.newText{ parent = state.group, text = "Nothing published yet.",
      x = x + w * 0.5, y = listTop + 40, font = native.systemFont, fontSize = 13 }
    empty:setFillColor(0.45, 0.45, 0.48)
  end

  local first = (state.page - 1) * ROWS_PER_PAGE + 1
  for index = first, math.min(#rows, first + ROWS_PER_PAGE - 1) do
    local row = rows[index]
    local offset = (index - first) * ROW_H
    local card = display.newRoundedRect(state.group, x + w * 0.5, listTop + offset + ROW_H * 0.5,
      w - 32, ROW_H - 8, 8)
    card:setFillColor(0.99, 0.98, 0.96, 1)

    local thumbPath = paths.thumbnail(row.id)
    local thumb
    if paths.exists(thumbPath) then
      -- the 3-argument overload takes a filename relative to a base directory; an absolute path is
      -- refused by newImageRect even when the file is right there
      local ok, image = pcall(display.newImageRect, state.group, thumbPath,
        system.ApplicationSupportDirectory, 44, 44)
      if ok and image then thumb = image end
    end
    if thumb then
      thumb.x, thumb.y = x + 46, listTop + offset + ROW_H * 0.5
    else
      local block = display.newRoundedRect(state.group, x + 46, listTop + offset + ROW_H * 0.5,
        44, 44, 6)
      block:setFillColor(0.88, 0.85, 0.8, 1)
      local day = display.newText{ parent = state.group, text = row.date:sub(9, 10),
        x = x + 46, y = listTop + offset + ROW_H * 0.5, font = native.systemFontBold,
        fontSize = 15 }
      day:setFillColor(0.3, 0.28, 0.25)
    end

    local title = display.newText{ parent = state.group, text = row.title, x = x + 76,
      y = listTop + offset + 20, width = w - 220, font = native.systemFontBold, fontSize = 13 }
    title.anchorX = 0
    title:setFillColor(0.1, 0.1, 0.12)

    local meta = display.newText{ parent = state.group,
      text = format.date(row.date) .. (row.latest and " · LATEST" or "") ..
        (row.durationSec and (" · " .. format.duration(row.durationSec)) or ""),
      x = x + 76, y = listTop + offset + 40, width = w - 200, font = native.systemFont, fontSize = 10 }
    meta.anchorX = 0
    meta:setFillColor(0.45, 0.45, 0.48)

    local r, g, b = rowColour(row)
    local badge = ui.badge(state.group, x + w - 116, listTop + offset + 20, badgeText(row), { r, g, b })

    if row.state == "downloading" then
      local track = display.newRoundedRect(state.group, x + w - 66, listTop + offset + 40, 84, 4, 2)
      track:setFillColor(0.85, 0.85, 0.86, 1)
      local fill = display.newRoundedRect(state.group, x + w - 108 + 42 * (row.progress or 0),
        listTop + offset + 40, 84 * math.max(row.progress or 0, 0.02), 4, 2)
      fill:setFillColor(0.15, 0.4, 0.85, 1)
    end

    local hit = display.newRect(state.group, x + w * 0.5, listTop + offset + ROW_H * 0.5,
      w - 32, ROW_H - 8)
    hit:setFillColor(0, 0, 0, 0.001)
    hit.isHitTestable = true
    local started = nil
    hit:addEventListener("touch", function(event)
      if event.phase == "began" then
        started = system.getTimer()
      elseif event.phase == "ended" then
        local held = started and (system.getTimer() - started) or 0
        started = nil
        if held > 500 and row.state == "complete" then
          confirmDelete(row)
        else
          onTap(row)
        end
      end
      return true
    end)
  end

  -- pager
  if #rows > ROWS_PER_PAGE then
    local pages = math.ceil(#rows / ROWS_PER_PAGE)
    local label = display.newText{ parent = state.group, text = state.page .. " / " .. pages,
      x = x + w * 0.5, y = y + 42, font = native.systemFontBold, fontSize = 11 }
    label:setFillColor(0.4, 0.4, 0.43)
    if state.page > 1 then
      local previous = ui.chip{ x = x + w * 0.5 - 70, y = y + 42, width = 30, height = 20,
        label = "‹", onTap = function() state.page = state.page - 1 M.refresh() end }
      state.group:insert(previous)
    end
    if state.page < pages then
      local nextChip = ui.chip{ x = x + w * 0.5 + 70, y = y + 42, width = 30, height = 20,
        label = "›", onTap = function() state.page = state.page + 1 M.refresh() end }
      state.group:insert(nextChip)
    end
  end
end

local function renderFooter()
  local x, y, w, h = ui.plate()
  local index = journey().index()
  local rows = state.rows or {}
  local bytes = 0
  for _, row in ipairs(rows) do
    if row.state == "complete" or row.state == "stale" then
      bytes = bytes + (row.bytes or 0)
    end
  end
  local text = format.count(#rows, "journey") .. " · " .. format.bytes(bytes) .. " on device"
  if not journey().entitled() then text = text .. " · locked" end
  local label = display.newText{ parent = state.group, text = text, x = x + w * 0.5,
    y = ui.stripCentreY(), font = native.systemFont, fontSize = 10 }
  label:setFillColor(0.45, 0.45, 0.48)
end

--- Repaint from the store. Never rebuilds the page: one group is cleared and redrawn in place.
function M.refresh()
  if not state.group then return end
  for index = state.group.numChildren, 1, -1 do
    state.group[index]:removeSelf()
  end
  state.rows = journey().rows()
  local titleX, titleY, titleW = ui.plate()
  local title = display.newText{ parent = state.group, text = "JOURNEY ARCHIVE",
    x = titleX + titleW * 0.5, y = titleY + 22, font = native.systemFontBold, fontSize = 16 }
  title:setFillColor(0.12, 0.12, 0.14)
  renderRows()
  renderFooter()
  local x, y, w, h = ui.plate()
  -- language: the chip shows the code being read and opens a dropdown of what the catalog has
  local catalog = require("custom.journey.catalog")
  local langs = catalog.langs(journey().index())
  if #langs > 1 then
    local active = catalog.lang(journey().index())
    local picker = ui.chip{ x = x + 30, y = ui.stripCentreY(), width = 44, height = 22,
      label = active:upper(), fill = { 0.30, 0.33, 0.38, 0.92 },
      onTap = function()
        if state.langMenu then
          state.langMenu:removeSelf()
          state.langMenu = nil
          return
        end
        local menu = display.newGroup()
        state.group:insert(menu)
        local boxH = 28 * #langs + 8
        local box = display.newRoundedRect(menu, x + 30, ui.stripCentreY() - 12 - boxH * 0.5,
          120, boxH, 8)
        box:setFillColor(0.12, 0.13, 0.15, 0.96)
        for index, lang in ipairs(langs) do
          local row = ui.chip{ x = x + 30, y = ui.stripCentreY() - 20 - (#langs - index) * 28,
            width = 112, height = 24, label = (lang == active) and ("● " .. lang:upper()) or lang:upper(),
            onTap = function()
              catalog.setLang(journey().index(), lang)
              require("custom.journey.index_json").save(journey().index())
              journey().stores():refresh()
              if state.langMenu then state.langMenu:removeSelf() state.langMenu = nil end
              log("language -> %s", lang)
              require("custom.journey.viewer").close()
              M.refresh()
            end }
          menu:insert(row)
        end
        state.langMenu = menu
      end }
    state.group:insert(picker)
  end
  local latest = ui.chip{ x = x + w - 46, y = ui.stripCentreY(), width = 92,
    label = "LATEST", fill = { 0.12, 0.12, 0.14, 0.92 },
    onTap = function() gotoPage("latest", "slideRight") end }
  state.group:insert(latest)
  log("repaint rows=%d page=%d", #(state.rows or {}), state.page)
end

-- ------------------------------------------------------------------ lifecycle

local function build(UI)
  state.UI = UI
  state.page = 1
  if state.group then state.group:removeSelf() end
  state.group = display.newGroup()

  M.refresh()

  if state.unsubscribe then state.unsubscribe() end
  state.unsubscribe = journey().stores():subscribe(function()
    M.refresh()
  end)

  local gate = journey().entitlement()
  gate:onChange(function(active, reason)
    log("entitlement active=%s reason=%s — repainting without a rebuild", tostring(active),
      tostring(reason))
    M.refresh()
  end)

  log("built rows=%d", #(state.rows or {}))

  -- Scripted evidence runs (the Simulator delivers no synthetic clicks to Corona objects). Never set
  -- in a build; each step logs so a screenshot can be matched to a line.
  local env = require("env")
  -- scripted gate runs: `env.journeyAutoLang = "ja"` switches language without a tap (the Simulator
  -- never delivers a synthetic tap to a Corona object, KNOWN-ISSUES 19)
  local autoLang = rawget(env, "journeyAutoLang")
  if autoLang then
    timer.performWithDelay(900, function()
      require("custom.journey.catalog").setLang(journey().index(), autoLang)
      require("custom.journey.index_json").save(journey().index())
      journey().stores():refresh()
      log("auto: language -> %s", tostring(autoLang))
      M.refresh()
    end)
  end

  local step = rawget(env, "journeyAutoArchive")
  if step == "purchase" then
    timer.performWithDelay(1500, function()
      log("auto: paywall")
      paywall()
    end)
    timer.performWithDelay(4500, function()
      log("auto: purchase")
      journey().entitlement():purchase(function(active, reason)
        log("auto: purchase active=%s reason=%s", tostring(active), tostring(reason))
        M.refresh()
      end)
    end)
  elseif step == "paywall" then
    timer.performWithDelay(1500, function() log("auto: paywall"); paywall() end)
  elseif step == "viewer" then
    local id = rawget(env, "journeyAutoViewerId") or "2026-01-01"
    timer.performWithDelay(1500, function()
      log("auto: viewer.open %s", id)
      local ok, err = require("custom.journey.viewer").open(id, "html")
      log("auto: viewer.open ok=%s err=%s", tostring(ok), tostring(err))
    end)
    if rawget(env, "journeyAutoViewerToggle") ~= false then
      timer.performWithDelay(5000, function()
        log("auto: viewer.show video")
        require("custom.journey.viewer").show("video")
      end)
    end
    timer.performWithDelay(8000, function()
      log("auto: viewer orientation")
      require("custom.journey.viewer").onOrientation()
    end)
  elseif step == "viewerback" then
    -- measurement only: the viewer is still open, then the page changes under it
    local id = rawget(env, "journeyAutoViewerId") or "2026-01-01"
    timer.performWithDelay(1500, function()
      log("auto: viewer.open %s", id)
      require("custom.journey.viewer").open(id, "html")
    end)
    timer.performWithDelay(3500, function()
      log("auto: viewer.show video")
      require("custom.journey.viewer").show("video")
    end)
    timer.performWithDelay(6000, function()
      log("auto: viewer.show html (toggle back, must unpark the web view)")
      require("custom.journey.viewer").show("html")
    end)
    timer.performWithDelay(11000, function()
      log("auto: goto latest with the viewer still open")
      gotoPage("latest", "slideRight")
    end)
  elseif step == "download" then
    local id = rawget(env, "journeyAutoDownloadId") or "2026-02-01"
    timer.performWithDelay(1200, function()
      log("auto: download %s", id)
      journey().download(id, function(ok, note)
        log("auto: download %s ok=%s note=%s", id, tostring(ok), tostring(note))
      end)
    end)
  elseif step == "delete_all" then
    timer.performWithDelay(1200, function()
      local ids = {}
      for id, record in pairs(journey().index().downloads or {}) do
        if record.status == "complete" or record.status == "stale" then ids[#ids + 1] = id end
      end
      table.sort(ids)
      for _, id in ipairs(ids) do
        log("auto: delete %s", id)
        journey().delete(id, function(ok) log("auto: delete %s ok=%s", id, tostring(ok)) end)
      end
    end)
    timer.performWithDelay(4000, function()
      log("auto: back to latest")
      gotoPage("latest", "slideRight")
    end)
  elseif step == "delete" then
    local id = rawget(env, "journeyAutoDeleteId") or "2026-01-01"
    timer.performWithDelay(1500, function()
      log("auto: delete %s", id)
      journey().delete(id, function(ok) log("auto: delete ok=%s", tostring(ok)) end)
    end)
    timer.performWithDelay(4000, function()
      log("auto: back to latest")
      gotoPage("latest", "slideRight")
    end)
  end
end

function M:didShow(UI)
  if UI.page ~= "archive" then
    if state.group then state.group:removeSelf() state.group = nil end
    if state.unsubscribe then state.unsubscribe() state.unsubscribe = nil end
    return
  end
  timer.performWithDelay(50, function()
    local ok, err = pcall(build, UI)
    if not ok then log("build failed: %s", tostring(err)) end
  end)
end

function M:didHide()
  closeModal()
  -- a native view is outside the scene graph and survives a page transition (UI ref §4.0), so
  -- leaving this page with the viewer open would leave the movie over the next page
  require("custom.journey.viewer").close()
  if state.unsubscribe then state.unsubscribe() state.unsubscribe = nil end
  if state.group then state.group:removeSelf() state.group = nil end
end

--- Rotation: every coordinate in this component is derived from `ui.plate()`, so a repaint is the
--- whole of the relayout (T-5.1).
function M:onOrientation()
  if state.group then timer.performWithDelay(150, function() M.refresh() end) end
end

function M:destroy() M:didHide() end

return M
