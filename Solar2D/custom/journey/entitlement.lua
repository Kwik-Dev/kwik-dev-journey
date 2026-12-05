-- custom/journey/entitlement.lua — one gate, three providers, one id (AD-13, R-51).
--
-- The archive asks this module one question (`entitled()`) and calls two verbs (`purchase`,
-- `restore`). Which store answers is decided once, at boot, from `targetAppStore`:
--
--   apple | google | amazon   → providers/apple.lua   (iap_badger covers all three)
--   anything else             → providers/polar.lua   (licence key, no store, no commission)
--
-- The in-memory answer is the provider's; `index.json → entitlement` is the cache that lets the
-- archive render before the store answers (`R-38`). Reconciliation is one-way: the store may grant
-- over the cache, never the reverse (`R-39`).

local config = require("custom.journey.config")
local index_json = require("custom.journey.index_json")

local M = {}

local function log(fmt, ...)
  print("[journey] " .. string.format(fmt, ...))
end

--- Which provider this build talks to. Public identifiers only, so this is testable.
function M.pickProvider(options)
  options = options or {}
  local store = options.targetAppStore or (system.getInfo and system.getInfo("targetAppStore"))
  if store == "apple" or store == "google" or store == "amazon" then
    return "apple"
  end
  -- a dev build on the Simulator has its own store, and the Simulator can fake a purchase
  if options.devProvider and (options.target or config.target()) == "dev" then
    return options.devProvider
  end
  return "polar"
end

function M.new(deps)
  deps = deps or {}
  local self = {
    config = deps.config or config,
    index_json = deps.index_json or index_json,
    -- lazy: a Polar build must never load iap_badger, and vice versa
    providers = deps.providers or setmetatable({}, {
      __index = function(t, key)
        local ok, module = pcall(require, "custom.journey.providers." .. tostring(key))
        if not ok then return nil end
        t[key] = module
        return module
      end,
    }),
    index = nil,
  }
  setmetatable(self, { __index = M })
  return self
end

function M.init(self, options)
  options = options or {}
  local target = options.target or self.config.target()
  local table_ = options.targetTable
  if not table_ then
    local ok, value = pcall(self.config.table)
    table_ = ok and value or {}
  end
  self.name = self.pickProvider{
    target = target,
    targetTable = table_,
    devProvider = table_.devProvider,
    targetAppStore = options.targetAppStore,
  }
  local provider = self.providers[self.name]
  if not provider then
    log("entitlement: no provider module for '%s'", tostring(self.name))
    self.name = "none"
    return false
  end
  self.provider = provider
  if provider.init then
    local ok, err = pcall(provider.init, {
      products = table_.products,
      orgId = table_.polarOrgId,
      sandbox = table_.polarSandbox,
      apiBase = table_.polarApiBase,
      salt = options.salt,
      iap = options.iap,
      -- `storeDebug` is the per-environment answer to "do purchases get faked?" (R-40). A beta
      -- device build sets it true in its env table; `options.storeDebug` overrides for one run.
      debugMode = (options.storeDebug ~= nil) and options.storeDebug or table_.storeDebug,
    })
    if not ok then
      log("entitlement: %s init failed: %s", tostring(self.name), tostring(err))
      return false
    end
  end
  if provider.onChange then
    provider.onChange(function(active, reason)
      local changed = self:cache(active, reason)
      if changed and self._onChange then self._onChange(active, reason) end
    end)
  end
  return true
end

function M.providerName(self)
  return self.name or "none"
end

function M.entitled(self)
  if self.config and self.config.load and self._mock then return true end
  local provider = self.provider
  if not provider then return false end
  local ok, value = pcall(provider.entitled)
  return ok and value == true
end

function M.state(self)
  local provider = self.provider
  if provider and provider.getState then
    local ok, value = pcall(provider.getState)
    if ok then return value end
  end
  return self:entitled() and "GRANTED" or "NOT_GRANTED"
end

function M.activationId(self)
  local provider = self.provider
  if provider and provider.record then
    local ok, record = pcall(provider.record)
    if ok and record then return record.activation_id end
  end
  return nil
end

--- Write what the provider says into the index cache. Returns true when the gate moved.
function M.cache(self, active, reason)
  if not self.index then return false end
  local _, changed = self.index_json.setEntitlement(self.index, {
    product = self.config.PRODUCT,
    provider = self:providerName(),
    active = active == true,
    state = self:state(),
    activationId = self:activationId(),
  })
  if changed then
    log("entitlement provider=%s active=%s reason=%s", self:providerName(), tostring(active),
      tostring(reason))
  end
  return changed
end

function M.attachIndex(self, index)
  self.index = index
  return self
end

--- Reconcile the cache against the provider (`R-39`): the store may grant, never the reverse.
function M.reconcile(self)
  if not self.provider then return false end
  local active = self:entitled()
  if active and self.index then
    return self:cache(true, "reconcile")
  end
  return false
end

function M.purchase(self, callback)
  if not self.provider then
    if callback then callback(false, "unavailable") end
    return
  end
  self.provider.purchase(function(ok, reason, product)
    local active = self:entitled()
    local changed = self:cache(active, reason)
    if callback then callback(active, reason, product, changed) end
  end)
end

function M.restore(self, callback)
  if not self.provider then
    if callback then callback(false, "unavailable") end
    return
  end
  self.provider.restore(function(ok, reason, product)
    local active = self:entitled()
    local changed = self:cache(active, reason)
    if callback then callback(active, reason, product, changed) end
  end)
end

function M.price(self, callback)
  if not self.provider then
    if callback then callback(nil) end
    return
  end
  if self.provider.price then
    self.provider.price(callback)
  else
    callback(nil)
  end
end

--- Polar only: a licence key typed into the paywall.
function M.activate(self, key, callback)
  local provider = self.provider
  if not (provider and provider.activate) then
    if callback then callback(false, "unavailable") end
    return
  end
  provider.activate(key, function(ok, state_)
    local active = self:entitled()
    self:cache(active, "activate")
    if callback then callback(ok, state_) end
  end)
end

function M.onChange(self, fn) self._onChange = fn end

return M
