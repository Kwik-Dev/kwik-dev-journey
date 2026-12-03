-- tests/stores_spec.lua — the reactive surface, headless.
--
-- nanostores is vendored (T-2.7) and patched (KNOWN-ISSUES §16), so this spec is also the
-- regression test for those patches: if `getValue`, `createDerived` or the listener signature
-- regress, the canary below fails before a grid does.

local stores = require("custom.journey.stores")
local catalog = require("custom.journey.catalog")
local index_json = require("custom.journey.index_json")

local function entry(id, files)
  return {
    id = id, date = id, title = "Title " .. id, subtitle = "", free = false,
    files = files or {
      html = { path = "journeys/" .. id .. "/journey.html", bytes = 10, sha256 = "a" },
      mp4 = { path = "journeys/" .. id .. "/journey.mp4", bytes = 20, sha256 = "b" },
    },
  }
end

local function k(id) return "main__en__" .. id end

local function index(journeys, downloads)
  return {
    schemaVersion = 1,
    catalog = { latest = journeys[1] and journeys[1].id, journeys = journeys },
    downloads = downloads or {},
    entitlement = { active = false },
  }
end

return {
  ["the canary proves the shim, the store and a derived value"] = function(t)
    local ok, value = stores.canary()
    t.eq(ok, true, "canary")
    t.eq(value, 20, "derived value")
  end,

  ["rows are recomputed from the index, not built by the grid"] = function(t)
    local s = stores.new{}
    local rows = s:setIndex(index({ entry("2026-02-01"), entry("2026-01-01") }), { entitled = false })
    t.eq(#rows, 2)
    t.eq(rows[1].state, "available")   -- latest is free by definition
    t.eq(rows[2].state, "locked")
    t.eq(#s:getRows(), 2)
  end,

  ["a listener sees a new row list exactly once"] = function(t)
    local s = stores.new{}
    local calls = 0
    local last
    s:subscribe(function(_, rows)
      calls = calls + 1
      last = rows
    end)
    s:setIndex(index({ entry("2026-01-01") }), { entitled = true })
    t.eq(calls, 1)
    t.eq(#last, 1)
  end,

  ["setProgress moves one card and reports only that card"] = function(t)
    local s = stores.new{}
    s:setIndex(index({ entry("2026-02-01"), entry("2026-01-01") }), { entitled = true })
    local changed = s:setProgress(k("2026-02-01"), 0.5)
    t.eq(#changed, 1)
    t.eq(changed[1].id, k("2026-02-01"))
    t.eq(s:getRow(k("2026-02-01")).progress, 0.5)
    t.eq(s:getRow(k("2026-01-01")).progress, 0)
  end,

  ["entitlement flips every locked row at once"] = function(t)
    local s = stores.new{}
    s:setIndex(index({ entry("2026-02-01"), entry("2026-01-01") }), { entitled = false })
    t.eq(s:getRow(k("2026-01-01")).state, "locked")
    s:setEntitled(true)
    t.eq(s:getRow(k("2026-01-01")).state, "available")
  end,

  ["getRow on an unknown id is nil, not an error"] = function(t)
    local s = stores.new{}
    s:setIndex(index({}), {})
    t.is_nil(s:getRow("2020-01-01"))
  end,

  ["an empty index yields an empty grid"] = function(t)
    local s = stores.new{}
    t.deep_eq(s:getRows(), {})
    s:setIndex(index_json.empty(), {})
    t.deep_eq(s:getRows(), {})
  end,
}
