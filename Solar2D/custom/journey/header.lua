-- custom/journey/header.lua — the store's header, shared by `latest` and `archive` (issues #5, #6).
--
-- One control band, drawn at the top of the plate:
--
--   ┌──────────────────────────────────────────────┐
--   │ CS  FX                        🌐 EN   ⚙      │  ← set abbreviations, globe, settings
--   │ Cloud sandbox · NEW                          │  ← selected set's title, NEW when not on disk
--   └──────────────────────────────────────────────┘
--
-- The set bar and the language chip are header controls, not footer ones: both decide what the page
-- is showing, so they sit above it on every store page. The bar is LOCKED while a transfer runs
-- (one queue, R-13) — pause/resume/cancel on the archive are the way out.
--
-- The component owns only its own group and its two popovers (language menu, settings sheet). A page
-- that repaints calls `render()` again; a page that leaves calls `reset()` so a popover cannot come
-- back with the next page.

local ui = require("custom.journey.ui")
local catalog = require("custom.journey.catalog")

local M = {}

M.BAR_H = 22
M.BAR_Y = 14
M.TITLE_Y = 38

-- Endonyms: a language is offered in its own language, which is what a user recognises.
local LANG_NAMES = { en = "English", ja = "日本語" }

local state = { group = nil, opts = nil, menuOpen = false, sheetOpen = false, autoSetDone = false }

local function log(fmt, ...)
  print("[journey] header " .. string.format(fmt, ...))
end

local function journey() return require("custom.journey") end

--- Tell the page whether a popover is up, so it can hide native views (they draw above everything).
local function notifyModal(opts)
  if opts and opts.onModal then
    local ok, err = pcall(opts.onModal, state.menuOpen == true or state.sheetOpen == true)
    if not ok then log("onModal failed: %s", tostring(err)) end
  end
end
local function indexJson() return require("custom.journey.index_json") end

function M.reset()
  state.menuOpen = false
  state.sheetOpen = false
  state.autoSetDone = false
  notifyModal(state.opts)
  if state.group then state.group:removeSelf() state.group = nil end
  state.opts = nil
end

-- ------------------------------------------------------------------ popovers

local function languageMenu(parent, anchorX, topY, langs, active, opts)
  local x, y, w, h = ui.plate()
  local boxW = 140
  local boxX = math.max(x + boxW * 0.5, math.min(x + w - boxW * 0.5, anchorX))
  local boxH = 28 * #langs + 8
  local box = display.newRoundedRect(parent, boxX, topY + boxH * 0.5, boxW, boxH, 8)
  box:setFillColor(0.12, 0.13, 0.15, 0.96)
  for index, lang in ipairs(langs) do
    local row = ui.chip{ x = boxX, y = topY + 4 + (index - 1) * 28 + 12, width = 132, height = 24,
      label = (lang == active) and ("● " .. (LANG_NAMES[lang] or lang)) or (LANG_NAMES[lang] or lang),
      onTap = function()
        state.menuOpen = false
        notifyModal(opts)
        catalog.setLang(journey().index(), lang)
        indexJson().save(journey().index())
        journey().stores():refresh()
        require("custom.journey.viewer").close()
        log("language -> %s", lang)
        if opts.onChange then opts.onChange("lang", lang) end
      end }
    parent:insert(row)
  end
end

--- Settings sheet (issue #5): which sets show, and in what order. Buttons, not drag — the Simulator
--- delivers no synthetic tap to a Corona object (KNOWN-ISSUES §19), so a scripted gate drives these.
local function settingsSheet(parent, opts)
  local index = journey().index()
  local sets = catalog.rawSets(index)
  local order = {}
  for _, id in ipairs(catalog.setPrefs(index).order) do order[#order + 1] = id end
  local function currentOrder()
    if #order > 0 then return order end
    local built = {}
    for _, candidate in ipairs(catalog.barSets(index)) do built[#built + 1] = candidate.id end
    return built
  end
  local function applied()
    catalog.setOrder(index, currentOrder())
    indexJson().save(index)
    journey().stores():refresh()
    log("sets order=%s shown=%s", table.concat(currentOrder(), ","), table.concat(
      (function() local ids = {} for id in pairs(catalog.setPrefs(index).shown) do ids[#ids + 1] = id end
        table.sort(ids) return ids end)(), ","))
    M.render(opts)
  end

  local x, y, w, h = ui.plate()
  local shade = display.newRect(parent, x + w * 0.5, y + h * 0.5, w, h)
  shade:setFillColor(0, 0, 0, 0.55)
  local cardH = math.min(h - 40, 96 + #sets * 34)
  local card = display.newRoundedRect(parent, x + w * 0.5, y + h * 0.5, w - 60, cardH, 10)
  card:setFillColor(0.98, 0.97, 0.95, 1)
  local heading = display.newText{ parent = parent, text = "SETS", x = x + w * 0.5,
    y = y + h * 0.5 - cardH * 0.5 + 22, font = native.systemFontBold, fontSize = 15 }
  heading:setFillColor(0.1, 0.1, 0.12)
  local hint = display.newText{ parent = parent, text = "Which sets appear in the bar, in what order.",
    x = x + w * 0.5, y = y + h * 0.5 - cardH * 0.5 + 44, width = w - 130,
    font = native.systemFont, fontSize = 11 }
  hint:setFillColor(0.35, 0.35, 0.38)

  for position, set in ipairs(sets) do
    local rowY = y + h * 0.5 - cardH * 0.5 + 72 + (position - 1) * 34
    local shown = catalog.isShown(index, set.id)
    local label = display.newText{ parent = parent, text = (shown and "✓ " or "· ") .. set.abbr
      .. "  " .. set.title, x = x + 44, y = rowY, width = w - 200,
      font = native.systemFontBold, fontSize = 12 }
    label.anchorX = 0
    label:setFillColor(shown and 0.1 or 0.55, shown and 0.1 or 0.55, shown and 0.12 or 0.58)

    local function move(delta)
      local list = currentOrder()
      local from = nil
      for i, id in ipairs(list) do if id == set.id then from = i end end
      if not from then list[#list + 1] = set.id from = #list end
      local to = math.max(1, math.min(#list, from + delta))
      if to ~= from then list[from], list[to] = list[to], list[from] end
      order = list
      applied()
    end

    local up = ui.chip{ x = x + w - 112, y = rowY, width = 24, height = 22, label = "↑",
      onTap = function() move(-1) end }
    local down = ui.chip{ x = x + w - 84, y = rowY, width = 24, height = 22, label = "↓",
      onTap = function() move(1) end }
    local toggle = ui.chip{ x = x + w - 44, y = rowY, width = 46, height = 22,
      label = shown and "HIDE" or "SHOW",
      fill = shown and { 0.35, 0.35, 0.38, 0.9 } or { 0.15, 0.4, 0.85, 0.95 },
      onTap = function()
        local ids = {}
        for _, candidate in ipairs(sets) do
          local visible = catalog.isShown(index, candidate.id)
          if candidate.id == set.id then visible = not shown end
          if visible then ids[#ids + 1] = candidate.id end
        end
        catalog.setShown(index, ids)
        indexJson().save(index)
        journey().stores():refresh()
        M.render(opts)
      end }
    parent:insert(up)
    parent:insert(down)
    parent:insert(toggle)
  end

  local done = ui.chip{ x = x + w * 0.5, y = y + h * 0.5 + cardH * 0.5 - 24, width = w - 120,
    height = 26, label = "DONE", fill = { 0.15, 0.4, 0.85, 0.95 },
    onTap = function()
      state.sheetOpen = false
      M.render(opts)
      notifyModal(opts)
    end }
  parent:insert(done)
end

--- Open the settings sheet without a tap (the scripted gate's door).
function M.settings()
  state.sheetOpen = true
  if state.opts then
    M.render(state.opts)
    notifyModal(state.opts)
  end
end

--- Open the language dropdown without a tap (the scripted gate's door).
function M.language()
  state.menuOpen = true
  if state.opts then
    M.render(state.opts)
    notifyModal(state.opts)
  end
end

-- ------------------------------------------------------------------ the band

--- Draw the header into `opts.parent`.
--- @param opts table { parent, locked = bool, onChange = function(kind, value), showTitle = bool }
function M.render(opts)
  opts = opts or {}
  if not opts.parent then return end
  if state.group then state.group:removeSelf() end
  state.opts = opts

  local x, y, w, h = ui.plate()
  local index = journey().index()
  local sets = catalog.barSets(index)
  local active = catalog.activeSet(index)
  local langs = catalog.langs(index)
  local activeLang = catalog.lang(index)
  local locked = opts.locked == true
  local group = display.newGroup()
  opts.parent:insert(group)
  state.group = group

  -- the set abbreviations, scrollable when they do not fit
  local container = display.newGroup()
  group:insert(container)
  container.y = y + M.BAR_Y
  local offset = 0
  for _, set in ipairs(sets) do
    local selected = set.id == active
    local chip = ui.chip{ x = offset + 18, y = 0, width = 36, height = M.BAR_H,
      label = (set.abbr ~= "" and set.abbr or "•"),
      fill = selected and { 0.16, 0.19, 0.24, 0.95 } or { 0.72, 0.73, 0.75, 0.95 },
      labelColour = selected and { 1, 1, 1 } or { 0.16, 0.18, 0.22 },
      onTap = function()
        if locked then return log("set bar locked while downloading") end
        if set.id == active then return end
        catalog.setActiveSet(index, set.id)
        indexJson().save(index)
        journey().stores():refresh()
        require("custom.journey.viewer").close()
        state.menuOpen = false
        log("set -> %s", set.id)
        if opts.onChange then opts.onChange("set", set.id) end
      end }
    container:insert(chip)
    offset = offset + 42
  end
  local reserve = (#langs > 1) and 92 or 44
  local viewWidth = w - reserve
  local contentWidth = offset + 4
  local barMax = math.max(0, contentWidth - viewWidth)
  container.x = x + 2
  if barMax > 0 then
    -- horizontal scroll: one transparent hit area, clamped so the bar cannot be dragged off screen
    local drag = { startX = nil, origin = 0 }
    local hit = display.newRect(group, x + viewWidth * 0.5, y + M.BAR_Y, viewWidth, M.BAR_H + 6)
    hit:setFillColor(0, 0, 0, 0.001)
    hit.isHitTestable = true
    hit:addEventListener("touch", function(event)
      if event.phase == "began" then
        drag.startX, drag.origin = event.x, container.x
      elseif event.phase == "moved" and drag.startX then
        local nextX = drag.origin + (event.x - drag.startX)
        container.x = math.max(x + 2 - barMax, math.min(x + 2, nextX))
      elseif event.phase == "ended" or event.phase == "cancelled" then
        drag.startX = nil
      end
      return true
    end)
  end

  if #langs > 1 then
    local globe = ui.chip{ x = x + w - 62, y = y + M.BAR_Y, width = 46, height = M.BAR_H,
      label = "🌐 " .. activeLang:upper(), fill = { 0.30, 0.33, 0.38, 0.92 },
      onTap = function()
        if locked then return log("language locked while downloading") end
        state.menuOpen = not state.menuOpen
        M.render(opts)
        notifyModal(opts)
      end }
    group:insert(globe)
  end

  local gear = ui.chip{ x = x + w - 18, y = y + M.BAR_Y, width = 30, height = M.BAR_H, label = "⚙",
    fill = { 0.35, 0.35, 0.38, 0.9 },
    onTap = function()
      if locked then return log("settings locked while downloading") end
      state.sheetOpen = not state.sheetOpen
      M.render(opts)
    end }
  group:insert(gear)

  -- the selected set's title, with NEW when its latest is not complete on disk. Landscape is too
  -- short for a second header line (it collided with the latest page's headline), so there the title
  -- shares the bar row, after the chips.
  local set = catalog.set(index, active)
  local isNew = set and catalog.setHasNew(index, set.id) or false
  if opts.showTitle ~= false and set then
    local landscape = w > h
    local titleY = landscape and (y + M.BAR_Y) or (y + M.TITLE_Y)
    local titleX = landscape and (x + 4 + math.min(contentWidth, viewWidth) + 12) or (x + 4)
    local titleW = landscape and math.max(80, w - (math.min(contentWidth, viewWidth) + reserve + 24))
      or (w - 92)
    local label = display.newText{ parent = group, text = set.title ~= "" and set.title or "Journeys",
      x = titleX, y = titleY, width = titleW, font = native.systemFontBold, fontSize = 13 }
    label.anchorX = 0
    label:setFillColor(0.1, 0.1, 0.12)
    if isNew then
      local badgeX = landscape and (label.x + label.width + 6) or (x + w - 10)
      local badge = display.newText{ parent = group, text = "NEW", x = badgeX, y = titleY,
        font = native.systemFontBold, fontSize = 10 }
      badge.anchorX = landscape and 0 or 1
      badge:setFillColor(0.85, 0.4, 0.1)
    end
  end
  log("bar sets=%d active=%s lang=%s new=%s locked=%s", #sets, tostring(active), activeLang,
    tostring(isNew), tostring(locked))

  -- scripted evidence runs: a set switch without a tap (the Simulator delivers none, §19)
  local autoSet = rawget(require("env"), "journeyAutoSet")
  if autoSet and autoSet ~= active and not state.autoSetDone and catalog.set(index, autoSet) then
    state.autoSetDone = true
    timer.performWithDelay(900, function()
      log("auto: set -> %s", tostring(autoSet))
      catalog.setActiveSet(index, autoSet)
      indexJson().save(index)
      journey().stores():refresh()
      require("custom.journey.viewer").close()
      if opts.onChange then opts.onChange("set", autoSet) end
    end)
  end

  if state.menuOpen and #langs > 1 then
    languageMenu(group, x + w - 62, y + M.BAR_Y + M.BAR_H + 8, langs, activeLang, opts)
  end
  if state.sheetOpen then settingsSheet(group, opts) end
  -- keep the page in sync: a repaint must not leave a previous "modal open" hiding the surfaces
  notifyModal(opts)
end

return M
