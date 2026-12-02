-- custom/components/journeyLatest.lua — what sits on the `latest` page around the two native slots
-- (T-4.3): the ARCHIVE chip, the "a newer journey is ready" affordance, and nothing else.
--
-- It is a *common* component (registered in main.lua) rather than a page component, because page
-- files are exporter output and may only carry a prelude line (AD-1).

local ui = require("custom.journey.ui")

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

local function build(UI)
  local journey = require("custom.journey")
  local layers = require("custom.journey.layers")
  local x, y, w, h = ui.plate()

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

  -- the bound source, in one line, so a support screenshot says what is on screen
  local src = layers.source(journey.index())
  local label = display.newText{ parent = group,
    text = (src.kind == "downloaded") and ("DOWNLOADED · " .. tostring(src.id)) or "EMBEDDED",
    x = x + w - 12, y = ui.stripCentreY(), font = native.systemFont, fontSize = 10 }
  label.anchorX = 1
  label:setFillColor(0.42, 0.42, 0.45)

  -- "a newer journey is ready": only when the catalog advertises something we are not showing
  if layers.pendingNewer(journey.index(), src) then
    local entry = journey.index() and journey.index().catalog
    local latestId = entry and entry.latest
    local fresh = display.newRoundedRect(group, x + w * 0.5, y + 14, w - 40, 26, 6)
    fresh:setFillColor(0.85, 0.55, 0.1, 0.95)
    local text = display.newText{ parent = group,
      text = "NEW JOURNEY READY · " .. tostring(latestId),
      x = x + w * 0.5, y = y + 14, font = native.systemFontBold, fontSize = 11 }
    text:setFillColor(1, 1, 1)
    log("affordance for %s (bound %s)", tostring(latestId), tostring(src.id))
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
  if UI.page ~= "latest" then
    if group then group:removeSelf() group = nil end
    return
  end
  state_visible = true
  -- `didShow` runs before the scene group is usable for natives and the chips; one frame is enough
  timer.performWithDelay(50, function()
    local ok, err = pcall(build, UI)
    if not ok then log("build failed: %s", tostring(err)) end
  end)
end

function M:didHide()
  state_visible = false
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
