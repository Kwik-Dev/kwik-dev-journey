-- custom/journey/providers/polar.lua — the licence-key provider, for builds with no app store.
--
-- Ported from `kwik5-siteground/Solar2D/license_manager.lua` (the module that ships in the Polar
-- demo), trimmed to what the store needs and rewritten around the index cache:
--
--   * Polar's license-key API is three calls — activate, validate, deactivate — and the state
--     machine is the siteground one, including OFFLINE_GRACE, because a customer on a plane is not
--     a pirate (`R-52`).
--   * the activation record is bound to the device id and carries an integrity digest, so copying
--     the file to another device fails closed. It is an integrity check, not authentication: the
--     authority is the server, and this only stops an accidental copy.
--   * the licence key itself never reaches `index.json` (`R-53`) — only the activation id does.

local json = require("json")
local paths = require("custom.journey.paths")

local M = { name = "polar" }

M.STATE = {
  NO_ACTIVATION = "NO_ACTIVATION",
  VALIDATING = "VALIDATING",
  GRANTED = "GRANTED",
  OFFLINE_GRACE = "OFFLINE_GRACE",
  NO_NETWORK = "NO_NETWORK",
  SERVER_ERROR = "SERVER_ERROR",
  REVOKED = "REVOKED",
  EXPIRED = "EXPIRED",
  USAGE_EXCEEDED = "USAGE_EXCEEDED",
  DEACTIVATED = "DEACTIVATED",
}

local state = M.STATE.NO_ACTIVATION
local saved = nil
local cfg = nil
local now = os.time

local function log(fmt, ...)
  print("[journey] polar " .. string.format(fmt, ...))
end

local function deviceId()
  return tostring(system.getInfo("deviceID") or "unknown")
end

local function digest(body)
  local ok, value = pcall(function()
    return crypto.digest(crypto.md5, (cfg.salt or "") .. body)
  end)
  return ok and value or ""
end

local function saveRecord(record)
  saved = record
  local body = json.encode({
    activation_id = record.activation_id,
    key = record.key,
    key_id = record.key_id,
    device = record.device,
    lastValidated = record.lastValidated,
  })
  paths.write(cfg.activationFile, digest(body) .. "\n" .. body)
end

local function loadRecord()
  local raw = paths.read(cfg.activationFile)
  if not raw then return nil end
  local hash, body = raw:match("^(%x+)\n(.*)$")
  if not hash or not body then return nil, "malformed" end
  if digest(body) ~= hash then return nil, "bad_digest" end
  local ok, decoded = pcall(json.decode, body)
  if not ok or type(decoded) ~= "table" then return nil, "bad_json" end
  if decoded.device ~= deviceId() then return nil, "other_device" end
  return decoded
end

local function request(path, payload, callback)
  local url = cfg.apiBase .. path
  local body = json.encode(payload)
  local function listener(event)
    if event.isError then
      state = M.STATE.NO_NETWORK
      return callback(false, M.STATE.NO_NETWORK, event.status)
    end
    local ok, decoded = pcall(json.decode, event.response or "")
    decoded = ok and decoded or {}
    if event.status == 200 then
      return callback(true, "OK", decoded)
    end
    local detail = tostring(decoded.detail or decoded.error or "")
    if event.status == 404 or detail:lower():find("not found") then
      state = M.STATE.NO_ACTIVATION
    elseif detail:lower():find("revoked") then
      state = M.STATE.REVOKED
    elseif detail:lower():find("expired") then
      state = M.STATE.EXPIRED
    elseif detail:lower():find("activation") then
      state = M.STATE.USAGE_EXCEEDED
    else
      state = M.STATE.SERVER_ERROR
    end
    callback(false, state, event.status, detail)
  end
  network.request(url, "POST", listener, {
    headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
    body = body,
    timeout = 15000,
  })
end

function M.init(options)
  options = options or {}
  cfg = {
    apiBase = options.apiBase or (options.sandbox and "https://sandbox-api.polar.sh"
      or "https://api.polar.sh"),
    orgId = options.orgId,
    activationFile = options.activationFile or "polar_activation.json",
    graceDays = options.graceDays or 7,
    salt = options.salt or "journey-polar-integrity",
  }
  local record, why = loadRecord()
  if record then
    saved = record
    state = M.STATE.NO_ACTIVATION  -- known, but not yet validated this run
  else
    saved = nil
    state = M.STATE.NO_ACTIVATION
    if why then log("activation file rejected: %s", tostring(why)) end
  end
  log("provider=polar api=%s activation=%s", cfg.apiBase, tostring(saved ~= nil))
  return true
end

function M.isGranted()
  return state == M.STATE.GRANTED or state == M.STATE.OFFLINE_GRACE
end

function M.entitled() return M:isGranted() end

function M.getState() return state end
function M.record() return saved end
function M.hasActivation() return saved ~= nil end

function M.activate(key, callback)
  if not (cfg and key and #key > 0) then
    if callback then callback(false, M.STATE.NO_ACTIVATION, "no key") end
    return
  end
  state = M.STATE.VALIDATING
  request("/v1/customer-portal/license-keys/activate", {
    key = key,
    organization_id = cfg.orgId,
    label = "kwik journey · " .. deviceId(),
  }, function(ok, note, payload)
    if not ok then
      if callback then callback(false, note) end
      return
    end
    saved = {
      activation_id = payload.id,
      key = key,
      key_id = payload.license_key_id,
      device = deviceId(),
      lastValidated = now(),
    }
    saveRecord(saved)
    state = M.STATE.GRANTED
    log("activated id=%s", tostring(payload.id))
    if callback then callback(true, state) end
  end)
end

function M.validate(callback)
  if not (cfg and saved) then
    state = M.STATE.NO_ACTIVATION
    if callback then callback(false, state) end
    return
  end
  state = M.STATE.VALIDATING
  request("/v1/customer-portal/license-keys/validate", {
    key = saved.key,
    organization_id = cfg.orgId,
    activation_id = saved.activation_id,
  }, function(ok, note)
    if ok then
      saved.lastValidated = now()
      saveRecord(saved)
      state = M.STATE.GRANTED
    elseif state == M.STATE.NO_NETWORK then
      local days = 0
      if saved.lastValidated then
        days = math.floor((now() - saved.lastValidated) / 86400)
      end
      if days <= cfg.graceDays then
        state = M.STATE.OFFLINE_GRACE
        log("offline grace: %d of %d days used", days, cfg.graceDays)
      end
    end
    if callback then callback(M.isGranted(), state, note) end
  end)
end

function M.deactivate(callback)
  if not (cfg and saved) then
    if callback then callback(true, M.STATE.DEACTIVATED) end
    return
  end
  request("/v1/customer-portal/license-keys/deactivate", {
    key = saved.key,
    organization_id = cfg.orgId,
    activation_id = saved.activation_id,
  }, function()
    saved = nil
    paths.remove(cfg.activationFile)
    state = M.STATE.DEACTIVATED
    if callback then callback(true, state) end
  end)
end

function M.price() return nil end       -- Polar prices are per checkout; the paywall asks the API
function M.purchase() end                -- there is nothing to purchase locally: activating IS it
function M.restore(callback)
  M.validate(callback)
end

function M.onChange(fn) M._onChange = fn end

return M
