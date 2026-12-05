-- tests/run.lua — the headless half of the test suite (design §17).
--
--     $ lua tests/run.lua            # from the repository root
--
-- No Simulator, no Solar2D: the pure modules (`paths`, `index_json`, `catalog`, `format`, `fsm`,
-- `bt`) are loaded against a fake filesystem and a pure-Lua JSON, so a rule that breaks shows up
-- here instead of in a screenshot. The Simulator half lives in docs/evidence + KNOWN-ISSUES.
--
-- `json` is a Solar2D plugin in the app and `pretty.json` here: same two calls (encode/decode).

package.path = table.concat({
  "Solar2D/custom/journey/vendor/?.lua",   -- the vendored nanostores, required as `nanostores`
  "Solar2D/?.lua",
  "Solar2D/?/init.lua",
  "Solar2D/lua_modules/?.lua",
  "Solar2D/lua_modules/?/init.lua",
  "./?.lua",
  package.path,
}, ";")

-- the app gets `json` from Solar2D's plugin; the suite carries its own codec (tests/json.lua) and
-- registers it under the same name so the modules' `require("json")` resolves here too
package.loaded["json"] = require("tests.json")
json = package.loaded["json"]

-- The vendored nanostores files require each other as `lib.*`; inside Solar2D the Kwik plugin
-- rewrites that prefix to `nanostores.lib.*` (its own require wrapper, KNOWN-ISSUES §16). Headless
-- there is no wrapper, so the suite supplies the same one-line mapping.
local realRequire = require
require = function(name)
  if type(name) == "string" and name:match("^lib%.") then
    name = "nanostores." .. name
  end
  return realRequire(name)
end

-- nanostores calls a global `setTimeout`; the app installs the Solar2D shim in journey.boot, so the
-- suite installs a no-op with the same shape.
_G.setTimeout = _G.setTimeout or function(_, _, _) return 0 end

-- the providers spec scripts its network with timers; headless, "later" is "now"
_G.timer = _G.timer or {
  performWithDelay = function(_, fn) if fn then fn() end return 0 end,
  cancel = function() end,
}

local H = require("tests.harness")

local specs = {
  "tests.format_spec",
  "tests.paths_spec",
  "tests.index_json_spec",
  "tests.catalog_spec",
  "tests.stores_spec",
  "tests.fsm_spec",
  "tests.bt_spec",
  "tests.providers_spec",
  "tests.remote_spec",
  "tests.viewer_spec",
  "tests.config_spec",
}

for _, name in ipairs(specs) do
  local ok, spec = pcall(require, name)
  if not ok then
    io.stderr:write("cannot load " .. name .. ": " .. tostring(spec) .. "\n")
    os.exit(1)
  end
  H.run(name:gsub("^tests%.", ""):gsub("%.", "::"), spec)
end

os.exit(H.report())
