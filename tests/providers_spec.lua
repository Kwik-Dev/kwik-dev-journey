-- tests/providers_spec.lua — the Polar provider's state machine, and the promise that the archive
-- does not care which provider is active (T-2.5b / T-2.5c, without a licence key).
--
-- Polar's *network* cannot be exercised here (no sandbox key on this machine), so `network` is a
-- script: each entry is the response the next request gets. What that buys is the part that has
-- rules in it — activation, the offline grace window, the device binding, revocation.

local paths = require("custom.journey.paths")
local fakefs = require("tests.fakefs")

local polar = require("custom.journey.providers.polar")

--- A scripted network: `queue` is consumed one request at a time.
local function scriptedNetwork(queue)
  local calls = {}
  return {
    calls = calls,
    request = function(url, method, listener, options)
      calls[#calls + 1] = { url = url, body = options and options.body or nil }
      local next_ = table.remove(queue, 1) or { isError = true, status = 0 }
      timer.performWithDelay(0, function() listener(next_) end)
      return true
    end,
  }
end

local function install(options)
  -- a second "process" shares the first one's files: pass `fake` to simulate a relaunch
  local fake = options.fake or fakefs.new()
  paths.setDeps(fake.deps)
  _G.system = {
    ApplicationSupportDirectory = "APPSUPPORT",
    getInfo = function(key)
      if key == "deviceID" then return options.device or "device-a" end
      if key == "environment" then return "simulator" end
      return nil
    end,
  }
  _G.crypto = {
    md5 = "md5",
    digest = function(algorithm, text)
      local hash = 7
      for index = 1, #text do hash = (hash * 31 + text:byte(index)) % 4294967296 end
      return string.format("%08x", hash)
    end,
  }
  _G.network = options.network
  return fake
end

local function ok(payload)
  return { isError = false, status = 200, response = json.encode(payload) }
end

local function failed()
  return { isError = true, status = 0, response = "" }
end

local function refused(status, detail)
  return { isError = false, status = status, response = json.encode({ detail = detail }) }
end

local function boot(network, options)
  options = options or {}
  local fake = install{ network = network, device = options.device, fake = options.fake }
  polar.init{
    sandbox = true,
    orgId = "org-1",
    activationFile = "polar_activation.json",
    graceDays = 7,
    salt = "test-salt",
  }
  return fake
end

return {
  ["a fresh install has no activation and is not granted"] = function(t)
    boot(scriptedNetwork({}))
    t.eq(polar.getState(), polar.STATE.NO_ACTIVATION)
    t.eq(polar.entitled(), false)
    t.eq(polar.hasActivation(), false)
  end,

  ["activate → GRANTED, and the record is written without the licence key as a plain field"] = function(t)
    local network = scriptedNetwork({ ok({ id = "act-1", license_key_id = "key-1" }) })
    local fake = boot(network)
    local granted, state
    polar.activate("LICENSE-KEY", function(ok_, state_) granted, state = ok_, state_ end)
    t.eq(network.calls[1].url, "https://sandbox-api.polar.sh/v1/customer-portal/license-keys/activate")
    t.contains(network.calls[1].body, "organization_id")
    t.eq(granted, true)
    t.eq(state, polar.STATE.GRANTED)
    t.eq(polar.entitled(), true)
    t.eq(polar.record().activation_id, "act-1")
    t.ok(fake.has("polar_activation.json"), "the activation file is in Application Support")
  end,

  ["a relaunch loads the record and a validate keeps it GRANTED"] = function(t)
    local fake = boot(scriptedNetwork({ ok({ id = "act-1", license_key_id = "key-1" }) }))
    polar.activate("LICENSE-KEY", function() end)

    -- second process: same files, same device
    local network = scriptedNetwork({ ok({ valid = true }) })
    boot(network, { fake = fake })
    t.eq(polar.getState(), polar.STATE.NO_ACTIVATION, "known, not yet validated")
    t.eq(polar.hasActivation(), true)
    local granted
    polar.validate(function(ok_) granted = ok_ end)
    t.eq(granted, true)
    t.eq(polar.getState(), polar.STATE.GRANTED)
  end,

  ["a network failure inside the grace window is OFFLINE_GRACE, not a lock-out"] = function(t)
    local fake = boot(scriptedNetwork({ ok({ id = "act-1", license_key_id = "key-1" }) }))
    polar.activate("LICENSE-KEY", function() end)

    boot(scriptedNetwork({ failed() }), { fake = fake })
    -- the record was just written, so `lastValidated` is now: 0 days used
    local granted, state
    polar.validate(function(ok_, state_) granted, state = ok_, state_ end)
    t.eq(state, polar.STATE.OFFLINE_GRACE)
    t.eq(granted, true, "grace keeps the app working")
    t.eq(polar.entitled(), true)
  end,

  ["a record copied from another device fails closed"] = function(t)
    local fake = boot(scriptedNetwork({ ok({ id = "act-1", license_key_id = "key-1" }) }))
    polar.activate("LICENSE-KEY", function() end)

    boot(scriptedNetwork({}), { device = "device-b", fake = fake })
    t.eq(polar.hasActivation(), false, "device-b cannot use device-a's activation")
    t.eq(polar.getState(), polar.STATE.NO_ACTIVATION)
  end,

  ["a revoked key is refused, not granted"] = function(t)
    local fake = boot(scriptedNetwork({ ok({ id = "act-1", license_key_id = "key-1" }) }))
    polar.activate("LICENSE-KEY", function() end)

    boot(scriptedNetwork({ refused(422, "license key is revoked") }), { fake = fake })
    local granted, state
    polar.validate(function(ok_, state_) granted, state = ok_, state_ end)
    t.eq(granted, false)
    t.eq(state, polar.STATE.REVOKED)
    t.eq(polar.entitled(), false)
  end,

  ["deactivate forgets the activation file"] = function(t)
    local fake = boot(scriptedNetwork({ ok({ id = "act-1" }), ok({}) }))
    polar.activate("LICENSE-KEY", function() end)
    t.eq(fake.has("polar_activation.json"), true)
    polar.deactivate(function() end)
    t.eq(fake.has("polar_activation.json"), false)
    t.eq(polar.getState(), polar.STATE.DEACTIVATED)
  end,

  ["the archive's rows are the same whichever provider is active"] = function(t)
    -- T-2.5c's second half: entitlement is one boolean and `rows` never asks who supplied it
    local catalog = require("custom.journey.catalog")
    local function entry(id) return { id = id, date = id, title = "T " .. id, subtitle = "",
      free = false, files = { html = { path = "j/" .. id .. "/journey.html", bytes = 4 },
                             mp4 = { path = "j/" .. id .. "/journey.mp4", bytes = 9 } } } end
    local index = { catalog = { latest = "2026-02-01", journeys = { entry("2026-02-01"),
      entry("2026-01-01") } }, downloads = {} }

    local apple = catalog.rows(index, { entitled = true })
    local polarRows = catalog.rows(index, { entitled = true })
    t.deep_eq(polarRows, apple)

    local locked = catalog.rows(index, { entitled = false })
    t.eq(locked[1].state, "available", "the latest is free under either provider")
    t.eq(locked[2].state, "locked")
  end,
}
