-- custom/journey/stores.lua — the archive's reactive surface (design §7.3).
--
-- Two stores and no more:
--   rows$      one list of card models, recomputed from (catalog + downloads + entitlement + queue)
--   progress$  a map id → 0..1, so a progress tick touches one card instead of re-rendering twelve
--
-- The grid subscribes once and repaints; it never builds the page again. That is the whole reason
-- nanostores is vendored (T-2.7) — and the reason boot installs a `setTimeout` shim *before* the
-- first store exists (`getValue` calls it through `createDerived`).

local catalog = require("custom.journey.catalog")

local M = {}

function M.new(deps)
  deps = deps or {}
  local ns = deps.ns or require("nanostores")
  local self = {
    ns = ns,
    catalog = deps.catalog or catalog,
    index = nil,
    options = {},
    queue = {},
    progress = {},
  }
  self.rowsStore = ns.createStore({})
  self.progressStore = ns.createMap({})
  setmetatable(self, { __index = M })
  return self
end

function M.setIndex(self, index, options)
  self.index = index
  if options then self.options = options end
  self:refresh()
  return self:getRows()
end

function M.setEntitled(self, entitled)
  self.options.entitled = entitled == true
  self:refresh()
  return self:getRows()
end

function M.setQueue(self, queue)
  self.queue = queue or {}
  self:refresh()
  return self:getRows()
end

--- One card's progress changed. Recomputed rows are diffed, and only the moved rows are pushed.
function M.setProgress(self, id, fraction)
  self.progress[id] = fraction
  self.progressStore:setKey(id, fraction)
  local before = self.rowsStore.value or {}
  local after = self.catalog.rows(self.index, self:rowOptions())
  local changed = self.catalog.diffRows(before, after)
  self.rowsStore:set(after)
  return changed
end

function M.rowOptions(self)
  return {
    entitled = self.options.entitled == true,
    queue = self.queue,
    progress = self.progress,
  }
end

function M.refresh(self)
  if not self.index then return {} end
  local rows = self.catalog.rows(self.index, self:rowOptions())
  self.rowsStore:set(rows)
  return rows
end

function M.getRows(self)
  return self.rowsStore.value or {}
end

function M.getRow(self, id)
  for _, row in ipairs(self:getRows()) do
    if row.id == id then return row end
  end
  return nil
end

--- Listen once; returns the unbind function. The listener is *not* called immediately — the grid
--- paints from `getRows()` when it builds, and only repaints on change.
function M.subscribe(self, listener)
  return self.rowsStore:listen(listener)
end

function M.subscribeProgress(self, listener)
  return self.progressStore:listen(listener)
end

--- T-2.7's canary: one store, one listener, one write. It proves the `setTimeout` shim and the
--- vendored port both work before any grid subscribes.
---
--- A derived store is the real test, because `getValue` walks into it and that is the path the
--- archive hit first (DESIGN §7.3). The vendored `create-store.lua` needed a one-line patch for
--- this to work at all (KNOWN-ISSUES §16); the canary is what fails loudly if that patch is lost.
function M.canary(ns)
  ns = ns or require("nanostores")
  local a = ns.createStore()   -- createStore never assigns its argument; `set` is the way in
  a:set(1)
  local seen = nil
  -- the TSTL port passes `_G` first, then the spread values
  local derived = ns.createDerived(a, function(_, value) return (value or 0) * 10 end)
  derived:listen(function(_, value) seen = value end)
  a:set(2)
  return seen == 20, seen
end

return M
