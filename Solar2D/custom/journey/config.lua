-- custom/journey/config.lua — endpoints, limits, ids, and the boot assertions that keep a
-- staging table out of a shipped build (design §5.3, T-2.8).
--
-- The per-environment tables live in `custom/config/env/{dev,stage,prod}.lua` and contain public
-- identifiers only (N-13). This module picks one, proves it is the one asked for, and merges in the
-- limits that are the same everywhere.

local env = require("env")

local M = {}

M.BOOK = "journey"
M.BUNDLE = "com.kwiksher.kwik5.journey"
M.PRODUCT = "journey_archive"          -- the store product (catalogue key)
M.ITEM = "unlock_journey_archive"      -- the inventory item the gate reads (R-48)
M.INVENTORY_FILE = "journey_store.txt" -- iap_badger writes this into Documents (KNOWN-ISSUES §15)
M.SCHEMA = 1

M.TARGETS = { "dev", "stage", "prod" }

M.limits = {
  catalogTimeoutMs = 15000,
  metaTimeoutMs = 30000,     -- C-13: network.download's default idle timeout is 30 s
  htmlTimeoutMs = 30000,
  mp4TimeoutMs = 120000,
  thumbTimeoutMs = 20000,
  shaMaxBytes = 32 * 1024 * 1024,   -- C-7: crypto.digest cannot stream, so sha only below this
  confirmBytes = 20 * 1000 * 1000,  -- R-27: ask before a big mobile download
  maxRetries = 3,
  retryDelays = { 2000, 6000, 15000 },
  chunkBytes = 4 * 1024 * 1024,     -- R-58: append in ≤ 4 MB reads
  saveThrottleMs = 250,             -- design §5.4
}

--- `env.target` when a build sets one, otherwise the mode decides: development → dev.
function M.target()
  local declared = rawget(env, "target")
  if declared and declared ~= "" then return declared end
  if env.mode == "production" then return "prod" end
  return "dev"
end

function M.table()
  local name = M.target()
  local ok, table_ = pcall(require, "custom.config.env." .. name)
  if not ok or type(table_) ~= "table" then
    return nil, "cannot load custom/config/env/" .. name .. ".lua: " .. tostring(table_)
  end
  return table_
end

--- Everything that must be true before the app talks to the network. Returns a list of problems.
function M.assertions(target)
  local problems = {}
  local ok, table_ = pcall(require, "custom.config.env." .. tostring(target))
  if not ok or type(table_) ~= "table" then
    problems[#problems + 1] = "target '" .. tostring(target) .. "' has no table"
    return problems
  end
  if table_.name ~= target then
    problems[#problems + 1] = string.format("env table says name='%s' but the target is '%s'",
      tostring(table_.name), tostring(target))
  end
  if type(table_.apiBase) ~= "string" or not table_.apiBase:match("^https?://") then
    problems[#problems + 1] = "apiBase is not an http(s) URL"
  elseif table_.apiBase:match("^http://") and not table_.allowInsecureHttp then
    problems[#problems + 1] = "http:// apiBase without allowInsecureHttp"
  end
  if target ~= "dev" then
    if table_.allowInsecureHttp then
      problems[#problems + 1] = target .. " must not allow insecure http"
    end
    if table_.mediaToken == false then
      problems[#problems + 1] = target .. " must require a media token (R-50)"
    end
    if table_.mockEntitled then
      problems[#problems + 1] = "mockEntitled must be false outside dev"
    end
  end
  if type(table_.products) ~= "table" or type(table_.products.apple) ~= "string" then
    problems[#problems + 1] = "products.apple is missing"
  end
  if target == "prod" and table_.polarSandbox then
    problems[#problems + 1] = "prod must not point at the Polar sandbox"
  end
  -- A static media token is a universal key: extract it from the IPA/APK and every paid journey
  -- downloads. Stage may carry one as a stopgap until T-7.6 mints tokens from a receipt; production
  -- may not, and this is the assertion that makes the shortcut safe by construction.
  if target == "prod" then
    if table_.devToken then
      problems[#problems + 1] = "prod must not ship a media token (devToken) — T-7.6 mints one"
    end
    if type(table_.devTokens) == "table" and next(table_.devTokens) ~= nil then
      problems[#problems + 1] = "prod must not ship media tokens (devTokens) — T-7.6 mints one"
    end
  end
  return problems
end

--- The resolved configuration, with the shared limits folded in.
function M.load()
  local target = M.target()
  local table_, err = M.table()
  if not table_ then error(err, 0) end
  local problems = M.assertions(target)
  local resolved = {
    target = target,
    targetTable = table_,
    problems = problems,
    apiBase = table_.apiBase,
    products = table_.products,
    limits = M.limits,
    logLevel = table_.logLevel or "info",
    mediaToken = table_.mediaToken == true,
    -- Static tokens are the pre-T-7.6 mechanism: `devToken` (one token, the dev lane) and
    -- `devTokens` (per journey id, stage). Both are public by construction — they live in a file
    -- that ships — which is why `prod` refuses them above.
    token = table_.devToken,
    tokens = table_.devTokens or {},
    mockEntitled = table_.mockEntitled == true,
    verifyAll = table_.verifyAll == true,
    seedFixtureDir = table_.seedFixtureDir,
    catalogUrl = table_.apiBase .. "/catalog",
  }

  --- The token for one journey, or nil when there is none.
  -- The Worker compares the token's `sub` to the id in the path, so a single shipped token can only
  -- unlock the one journey it names: `devTokens[id]` is the per-journey form.
  function resolved.tokenFor(id)
    return resolved.tokens[id] or resolved.token
  end

  return resolved
end

return M
