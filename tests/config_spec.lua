-- tests/config_spec.lua — env tables, targets, and the two assertions that keep a static media token
-- out of a shipped build (R-50, T-7.6).
--
-- `custom/journey/config.lua` reads `env.target`, loads `custom/config/env/<target>.lua` and refuses
-- to boot on a mismatch. That refusal is the only thing standing between "stage carries a token
-- until the entitlement endpoint exists" and "production ships a universal key to every paid
-- journey", so it is asserted here rather than trusted.

local function with_env(target, patch)
  local env = { target = target, mode = "production", lang = "" }
  package.loaded["env"] = env
  local name = "custom.config.env." .. target
  package.loaded[name] = nil
  local table_ = dofile("Solar2D/custom/config/env/" .. target .. ".lua")
  for key, value in pairs(patch or {}) do table_[key] = value end
  package.loaded[name] = table_
  package.loaded["custom.journey.config"] = nil
  return require("custom.journey.config")
end

local function problems(target, patch)
  return with_env(target, patch).assertions(target)
end

return {
  ["every target's table names itself"] = function(t)
    for _, target in ipairs({ "dev", "stage", "prod" }) do
      local cfg = with_env(target).load()
      t.eq(cfg.target, target, target .. " target")
      t.eq(#cfg.problems, 0, target .. " has no problems: " .. table.concat(cfg.problems, "; "))
    end
  end,

  ["a copy-pasted stage table that forgot to rename itself is refused"] = function(t)
    local found = problems("stage", { name = "prod" })
    t.eq(#found, 1, "one problem")
    t.contains(found[1], "name='prod'", "names the mismatch")
  end,

  ["http:// is refused outside the dev lane"] = function(t)
    t.contains(table.concat(problems("stage", { allowInsecureHttp = false }), " "), "", "no-op")
    local found = problems("stage", { apiBase = "http://example.test/v1" })
    t.eq(#found, 1, "one problem")
    t.contains(found[1], "http://", "names the scheme")
  end,

  ["mockEntitled never leaves dev"] = function(t)
    t.eq(#problems("dev", { mockEntitled = true }), 0, "dev may fake the store")
    t.contains(table.concat(problems("prod", { mockEntitled = true }), " "), "mockEntitled",
      "prod refuses it")
  end,

  ["prod refuses a mediaToken = false"] = function(t)
    t.contains(table.concat(problems("prod", { mediaToken = false }), " "), "media token (R-50)",
      "prod must require a token")
  end,

  ["prod refuses a statically shipped token, in either form"] = function(t)
    t.contains(table.concat(problems("prod", { devToken = "jwt" }), " "), "devToken",
      "a single shipped token")
    t.contains(table.concat(problems("prod", { devTokens = { ["2026-01-01"] = "jwt" } }), " "),
      "devTokens", "a per-journey token table")
    t.eq(#problems("prod", { devTokens = {} }), 0, "an empty table is fine")
  end,

  ["stage may carry per-journey tokens until the entitlement endpoint exists"] = function(t)
    local cfg = with_env("stage", { devTokens = { ["2026-01-01"] = "one" } }).load()
    t.eq(#cfg.problems, 0, "no problems")
    t.eq(cfg.tokenFor("2026-01-01"), "one", "that journey")
    t.is_nil(cfg.tokenFor("2026-02-01"), "and no other")
  end,

  ["the dev lane's single token answers for any id"] = function(t)
    local cfg = with_env("dev", { devToken = "dev-token" }).load()
    t.eq(cfg.tokenFor("2026-01-01"), "dev-token", "fallback")
    t.eq(cfg.tokenFor("whatever"), "dev-token", "fallback")
  end,

  ["a journey id is the one in the bucket path, not the namespaced record key"] = function(t)
    local cfg = with_env("stage", { devTokens = { ["2026-01-01"] = "one" } }).load()
    t.is_nil(cfg.tokenFor("fixtures__en__2026-01-01"),
      "the Worker compares sub to the path segment, so the namespaced key must not resolve")
  end,
  ["storeDebug is per target: faked purchases are for the Simulator and the beta lane"] = function(t)
    -- R-40: the Simulator always fakes a purchase; a device follows its env table. This is the
    -- headless half — that `stage` turns it on and `prod` keeps it off — plus the provider's rule.
    t.eq(dofile("Solar2D/custom/config/env/dev.lua").storeDebug, true, "dev")
    t.eq(dofile("Solar2D/custom/config/env/stage.lua").storeDebug, true, "the iPad beta lane")
    t.eq(dofile("Solar2D/custom/config/env/prod.lua").storeDebug, false,
      "a shipped build that fakes a purchase hands the archive to everyone")

    package.loaded["env"] = { target = "stage", mode = "production" }
    local apple = require("custom.journey.providers.apple")
    local function on(environment)
      _G.system = { getInfo = function(key)
        if key == "environment" then return environment end
        return nil
      end }
    end

    on("simulator")
    t.eq(apple.debugMode{}, true, "the Simulator has no store to talk to")
    on("device")
    t.eq(apple.debugMode{ debugMode = true }, true, "a beta build asks for it")
    t.eq(apple.debugMode{ debugMode = false }, false, "prod keeps the real store")
    t.eq(apple.debugMode{}, false, "a device that did not ask must not fake a purchase")
  end,
}
