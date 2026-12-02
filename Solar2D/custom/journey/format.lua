-- custom/journey/format.lua — every string the archive shows, in one place.
--
-- Pure (no display/system), so the exact copy a card renders is testable headless. Decimal units
-- (1 MB = 1,000,000 B), which is what both stores' size strings and the footer use.

local M = {}

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

function M.bytes(n)
  n = tonumber(n) or 0
  if n < 1000 then return string.format("%d B", n) end
  if n < 1000 * 1000 then return string.format("%.0f kB", n / 1000) end
  if n < 1000 * 1000 * 1000 then return string.format("%.1f MB", n / 1000000) end
  return string.format("%.2f GB", n / 1000000000)
end

--- "2026-12-01" → "1 Dec 2026"; anything else is returned unchanged (the card falls back to it).
function M.date(iso)
  local year, month, day = tostring(iso or ""):match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  if not year then return tostring(iso or "") end
  local name = MONTHS[tonumber(month)]
  if not name then return tostring(iso) end
  return string.format("%d %s %s", tonumber(day), name, year)
end

--- 93 → "1:33", 3725 → "1:02:05"
function M.duration(seconds)
  local total = math.floor(tonumber(seconds) or 0)
  if total <= 0 then return "" end
  local hours = math.floor(total / 3600)
  local minutes = math.floor((total % 3600) / 60)
  local secs = total % 60
  if hours > 0 then
    return string.format("%d:%02d:%02d", hours, minutes, secs)
  end
  return string.format("%d:%02d", minutes, secs)
end

function M.count(n, singular, plural)
  n = tonumber(n) or 0
  if n == 1 then return "1 " .. singular end
  return string.format("%d %s", n, plural or (singular .. "s"))
end

function M.percent(fraction)
  local value = tonumber(fraction) or 0
  if value < 0 then value = 0 end
  if value > 1 then value = 1 end
  return string.format("%d%%", math.floor(value * 100 + 0.5))
end

return M
