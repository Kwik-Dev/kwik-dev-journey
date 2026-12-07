-- custom/journey/providers/apple.lua — the store provider, through `iap_badger`.
--
-- One provider covers every store `iap_badger` supports (Apple, Google, Amazon): the library
-- already abstracts them, and the only thing that changes is the `productNames` key it picks by
-- `targetAppStore`. That is why T-2.5c routes apple|google|amazon here and everything else to Polar.
--
-- Three measured rules (KNOWN-ISSUES §15, design §9.1/§9.2):
--   1. the library never saves by itself → call `iap.saveInventory()` after every grant and revoke;
--   2. the inventory file lands in `system.DocumentsDirectory`, not Application Support;
--   3. an entitlement read is `iap.getInventoryValue(item)`, never the product (`R-48`).

local config = require("custom.journey.config")

local M = { name = "apple" }

local iap = nil

local function log(fmt, ...)
  print("[journey] " .. string.format(fmt, ...))
end

--- Is this a run whose purchases are faked?
---
--- The Simulator always fakes (`R-40`). A DEVICE fakes only when the build asks for it, and a beta
--- build does: `storeDebug = true` in the environment table turns an iPad into a device whose store
--- answers from the catalogue, so the paywall can be exercised without an App Store account, a
--- sandbox tester or a review cycle. `env.journeyStoreDebug` is the one-off override for a build that
--- did not set the table key.
---
--- On device `iap_badger` shows its own "Running IAP Badger in debug mode on device" alert at init;
--- that alert is the proof the flag took effect, so do not silence it.
function M.debugMode(options)
  if system.getInfo("environment") == "simulator" then return true end
  if type(options) == "table" and options.debugMode ~= nil then return options.debugMode == true end
  local ok, env = pcall(require, "env")
  return ok and type(env) == "table" and rawget(env, "journeyStoreDebug") == true
end

--- `onChange(active, reason)` is how the façade learns that a restore or a refund moved the gate.
function M.init(options)
  options = options or {}
  if iap then return true end
  iap = options.iap or require("iap_badger")
  M._iap = iap

  local debugMode = M.debugMode(options)

  local catalogue = {
    products = {
      [config.PRODUCT] = {
        productNames = {
          apple = options.products and options.products.apple or config.PRODUCT,
          google = options.products and options.products.google or config.PRODUCT,
          amazon = options.products and options.products.amazon or config.PRODUCT,
        },
        productType = "non-consumable",
        -- fires on purchase AND restore: the single place entitlement is granted
        onPurchase = function()
          iap.setInventoryValue(config.ITEM, true)
          M.save()
          if M._onChange then M._onChange(true, "purchase") end
        end,
        -- the only hook that can close the gate again
        onRefund = function()
          iap.removeFromInventory(config.ITEM, true)   -- NOT removeInventoryValue (v18)
          M.save()
          if M._onChange then M._onChange(false, "refund") end
        end,
        simulatorTitle = "Journey Archive",
        simulatorDescription = "Unlock every past journey.",
        simulatorPrice = options.simulatorPrice or "$9.99",
      },
    },
    inventoryItems = {
      [config.ITEM] = { productType = "non-consumable", reportMissingAsZero = true },
    },
  }

  iap.init{
    catalogue = catalogue,
    filename = config.INVENTORY_FILE,
    -- The salt must be STABLE across app updates: iap_badger refuses a file whose hash used another
    -- salt, and that would erase a paid purchase on every release (KNOWN-ISSUES §16). It changes
    -- only when the inventory format changes, and then only with a migration.
    salt = options.salt or "journey-inventory-v1",
    -- Faked purchases: always on the Simulator, on a device only when `storeDebug` says so (R-40).
    -- iap_badger accepts this on a device and warns the player with an alert; there is no store call
    -- on the purchase path, so a build without an App Store account can still open the paywall.
    debugMode = debugMode,
    handleInvalidProductIDs = true,
    googleConvertOwnedPurchaseEvents = true,
    -- a bad hash must never look like "my purchase vanished" (design §9.2)
    badHashResponse = function()
      log("store inventory=bad_hash — prompting restore")
      if M._onBadHash then M._onBadHash() end
    end,
    failedListener = function(product, transaction)
      log("store failed product=%s", tostring(product))
      if M._onFailed then M._onFailed(product, transaction) end
    end,
    cancelledListener = function(product, transaction)
      log("store cancelled product=%s", tostring(product))
      if M._onFailed then M._onFailed(product, transaction) end
    end,
  }

  log("store provider=apple debug=%s", tostring(debugMode))
  if debugMode and system.getInfo("environment") ~= "simulator" then
    log("store FAKING PURCHASES on a device (storeDebug) — a beta build only, never an App Store one")
  end
  return true
end

function M.save()
  if iap and iap.saveInventory then
    local ok, err = pcall(iap.saveInventory)
    if not ok then log("store saveInventory failed: %s", tostring(err)) end
    return ok
  end
  return false
end

function M.entitled()
  if not iap then return false end
  return iap.getInventoryValue(config.ITEM) == true
end

function M.state()
  return M.entitled() and "GRANTED" or "NOT_GRANTED"
end

function M.price(callback)
  if not iap then return end
  local ok = pcall(function()
    iap.loadProducts(function(_, catalogue)
      local product = catalogue and catalogue[config.PRODUCT]
      callback(product and product.localizedPrice or nil)
    end)
  end)
  if not ok then callback(nil) end
end

function M.purchase(callback)
  if not iap then
    -- silence here is what made "the LOCKED button does nothing" a mystery on the first Android
    -- build: `iap` is only set by a successful init, and a failed init (the missing Google billing
    -- plugin, KNOWN-ISSUES §36e) left a provider that answered every tap with nothing
    log("store purchase unavailable: iap_badger is not initialised (see the init line above)")
    if callback then callback(false, "unavailable") end
    return
  end
  local ok, err = pcall(function()
    iap.purchase(config.PRODUCT, function(product, transaction)
      -- the catalogue's onPurchase already granted and saved
      callback(M.entitled(), "purchase", product or config.PRODUCT)
    end)
  end)
  if not ok then
    log("store purchase refused: %s", tostring(err))
    callback(false, "unavailable")
  end
end

function M.restore(callback)
  if not iap then
    log("store restore unavailable: iap_badger is not initialised")
    if callback then callback(false, "unavailable") end
    return
  end
  local ok, err = pcall(function()
    iap.restore(false, function(product, event)
      if event and event.firstRestoreCallback then
        callback(M.entitled(), M.entitled() and "restore" or "nothing", product)
      end
    end)
  end)
  if not ok then
    log("store restore refused: %s", tostring(err))
    callback(false, "unavailable")
  end
end

function M.onChange(fn) M._onChange = fn end
function M.onBadHash(fn) M._onBadHash = fn end
function M.onFailed(fn) M._onFailed = fn end

return M
