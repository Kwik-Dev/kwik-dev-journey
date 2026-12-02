--[[ Generated with https://github.com/TypeScriptToLua/TypeScriptToLua — PATCHED ]]
--
-- PATCHED (journey store, T-2.7). The generated version called `stores:map(...)`, a method that the
-- TypeScriptToLua runtime was supposed to install on all tables; in this Lua port nothing installs
-- it, so `createDerived` died with "attempt to call method 'map' (a nil value)" (KNOWN-ISSUES §16).
--
-- Rewritten with plain loops and the same semantics: compute once, subscribe to each store, push
-- the recomputed value into the derived store, and return one unbind for all of them.
require("lib.lualib_bundle");
local ____exports = {}
local ____init = require("lib.create-store")
local createStore = ____init.createStore
local ____init = require("lib.get-value")
local getValue = ____init.getValue

-- `__TS__Spread` returns an array, not a spread of arguments, so passing it straight to `cb` gave
-- the callback one table instead of N values. Unpack it.
local unpackValues = table.unpack or unpack

function ____exports.createDerived(stores, cb)
    -- PATCHED: a nanostore is a plain table, so `__TS__ArrayIsArray` said "array" and the loop
    -- below ran over zero elements. A store is recognisable by its `listen` method.
    if type(stores) ~= "table" or stores.listen ~= nil then
        stores = {stores}
    end
    local derived
    derived = createStore(
        function()
            local values = {}
            for index = 1, #stores do
                values[index] = getValue(stores[index])
            end
            derived:set(cb(_G, unpackValues(values)))

            local unbinds = {}
            for index = 1, #stores do
                local position = index
                unbinds[index] = stores[index]:listen(
                    function(_, value)
                        values[position] = value
                        derived:set(cb(_G, unpackValues(values)))
                    end
                )
            end
            return function()
                for index = 1, #unbinds do
                    unbinds[index](_G)
                end
            end
        end
    )
    return derived
end
return ____exports
