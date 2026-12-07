-- custom/journey.lua — the store's public face and its boot sequence (design §5.1, §5.3).
--
-- `main.lua` calls `boot{}` once, after the plugin is required and before `kwik.bootstrap`. Every
-- step is pcall-guarded: a broken store must leave a working app that says why in the log (R-19),
-- never a white screen.
--
--   main.lua
--    └─ journey.boot{ book, page }
--        0. setTimeout shim            before the first nanostore exists (DESIGN §7.3)
--        1. config                     endpoints, limits, env assertions (T-2.8)
--        2. native_dir.install()       the per-layer base-dir patch (§6.2) — before the preludes run
--        3. paths.ensure()             journeys/, thumbs/
--        4. index_json.load()          quarantine + rebuild on corruption (T-2.2)
--        5. reconcile()                adopt folders, demote missing files (R-5)
--        6. entitlement.init()         select the provider, read the gate
--        7. stores canary + rows$      the grid's data, before any UI exists
--        8. sync()                     conditional GET /v1/catalog, one timer later

-- The vendored libraries have to be reachable *before* the requires below run: `stores` requires
-- `nanostores` at load time, which is what makes this a module-scope concern rather than part of
-- `boot()` (it used to live there, and arrived one require too late).
--
-- There are two copies of the library on disk and only one of them is ours:
--   Solar2D/lua_modules/nanostores/          installed by `kwik install`, gitignored, upstream
--   Solar2D/custom/journey/vendor/nanostores  this repository, committed, and PATCHED (KNOWN-ISSUES
--                                             §16: upstream's create-store prints with pairs(init)
--                                             and calls init(_G) unconditionally, so a store made from
--                                             a plain table died on the first listen)
-- The entry below prepends the vendored tree so the Simulator loads the patched copy; the mapping
-- here keeps a device build on the same copy. Pointing at lua_modules would silently run unpatched
-- code inside the patched entry module.
--
-- In the Simulator the vendored tree resolves through package.path. A device build has no .lua files
-- at all — every script is packed into resource.corona-archive under its flattened name — so
-- `require("nanostores")` asks the archive for nanostores.lu while the file is
-- custom.journey.vendor.nanostores.lu, and the vendored library's own `require("lib.…")` calls are
-- custom.journey.vendor.nanostores.lib.….lu. Map both onto their packed names; the loader is never
-- consulted in the Simulator.
--
-- `pathForFile("")` has no trailing separator on a device (it has one in the Simulator), which is why
-- the entry below spells the separator out: without it the path came out as
-- "…/Kwik-Dev Journey.appcustom/journey/vendor/?.lua".
package.path = (system.pathForFile("", system.ResourceDirectory) or "") .. "/custom/journey/vendor/?.lua;"
  .. package.path

if system.getInfo("environment") ~= "simulator" then
  local loaders = package.loaders or package.searchers
  if loaders then
    local traced = 0
    loaders[#loaders + 1] = function(name)
      if type(name) ~= "string" or #name > 64 then return "\n\tno vendor fallback" end
      local packed
      if name == "nanostores" or name:sub(1, 11) == "nanostores." then
        packed = "custom.journey.vendor." .. name
      elseif name:sub(1, 4) == "lib." then
        packed = "custom.journey.vendor.nanostores." .. name
      else
        return "\n\tno vendor fallback for " .. name
      end
      local ok, module = pcall(rawRequire or require, packed)
      if traced < 20 then
        traced = traced + 1
        io.stderr:write(string.format("[vendor] %s -> %s%s\n", name, ok and "ok" or "missing",
          ok and "" or (": " .. tostring(module))))
      end
      if ok and module ~= nil then return function() return module end end
      return "\n\tno packed " .. packed
    end
  end
end

local config = require("custom.journey.config")
local paths = require("custom.journey.paths")
local index_json = require("custom.journey.index_json")
local catalog = require("custom.journey.catalog")
local stores = require("custom.journey.stores")
local entitlement = require("custom.journey.entitlement")
local remote = require("custom.journey.remote")
local native_dir = require("custom.journey.native_dir")

local J = {}

J.SCHEMA = 1

local function log(fmt, ...)
  print("[journey] " .. string.format(fmt, ...))
end

J.log = log

local function guard(step, fn)
  local ok, result = pcall(fn)
  if not ok then
    log("%s failed: %s", step, tostring(result))
    return nil
  end
  return result
end

-- ------------------------------------------------------------------ state the UI reads

function J.index() return J._index end
function J.config() return J._config end
function J.stores() return J._stores end
function J.entitlement() return J._entitlement end
function J.rows() return J._stores and J._stores:getRows() or {} end
function J.entitled() return J._entitlement and J._entitlement:entitled() or false end

-- ------------------------------------------------------------------ boot

function J.boot(options)
  options = options or {}
  J._options = options

  -- 0. nanostores calls a global `setTimeout` that Solar2D does not define, and `getValue` reaches
  --    it through `createDerived` — so the shim has to exist before the first store, not after.
  -- nanostores is vendored because `Solar2D/lua_modules/` is gitignored (T-2.7). Its generated
  -- files require each other as `lib.*`, so the vendored directory goes on package.path once.
  --
  -- `or ""` is load-bearing on Android: `pathForFile("")` is nil in a packed build, and this line
  -- is a copy of the guarded entry at the top of this file — the copy is what crashed `boot()` on the
  -- first Android device build (`journey.lua:120: attempt to concatenate a nil value`).
  package.path = (system.pathForFile("", system.ResourceDirectory) or "") .. "/custom/journey/vendor/?.lua;"
    .. package.path

  if rawget(_G, "setTimeout") == nil then
    _G.setTimeout = function(_, fn, milliseconds)
      return timer.performWithDelay(math.max(1, math.floor(milliseconds or 0)), fn)
    end
    log("boot shim setTimeout installed")
  end

  -- 1. configuration
  local cfg = guard("config", config.load)
  if not cfg then
    log("boot config=broken — the store is disabled for this run")
    J._disabled = true
    return J
  end
  J._config = cfg
  for _, problem in ipairs(cfg.problems or {}) do
    log("config problem: %s", problem)
  end
  if #(cfg.problems or {}) > 0 then
    log("boot config=refused target=%s", cfg.target)
    J._disabled = true
    return J
  end

  -- 2. the per-layer base-dir patch must be in place before any page prelude runs
  if (cfg.targetTable.sourceMode or "layers") == "layers" then
    guard("native_dir", native_dir.install)
  end

  -- 3. the directories the record talks about, and the orphans a killed transfer leaves behind.
  --    `network.download` streams into `download-<uuid>` and only renames on "ended", so a process
  --    death leaves a file nobody references (KNOWN-ISSUES §18). Sweep them at boot.
  guard("paths", function()
    paths.mkdir(paths.JOURNEYS_DIR())
    paths.mkdir(paths.THUMBS_DIR())
    local swept = 0
    local function sweep(dir)
      local prefix = (dir == "") and "" or (dir .. "/")
      for _, name in ipairs(paths.list(dir)) do
        if name:match("^download%-.+") or name:match("%.part$") or name:match("%.chunk$") then
          if paths.remove(prefix .. name) then swept = swept + 1 end
        end
      end
    end
    sweep("")
    sweep(paths.THUMBS_DIR())
    if swept > 0 then log("boot swept %d interrupted transfer file(s)", swept) end
  end)

  -- 4 + 5. the record
  local index = guard("index_json.load", function()
    local loaded, status, note = index_json.load({ book = options.book or config.BOOK })
    log("index status=%s%s", tostring(status), note and (" note=" .. tostring(note)) or "")
    if status == "rebuilt" then log("index rebuilt from folders (the old file is index.json.bad)") end
    if status == "unsupported" then log("index schema unsupported — read-only this run") end
    J._indexStatus = status
    return loaded
  end)
  if not index then
    J._disabled = true
    return J
  end
  J._index = index

  -- US-9: a process death leaves `downloading`/`verifying` behind, and neither is ever persisted
  -- as truth — demote them before anything reads the ledger.
  local fsm = require("custom.journey.fsm")
  for id, record in pairs(index.downloads) do
    if fsm.bootDemote(record) then
      guard("index_json.save", function() return index_json.save(index) end)
      log("boot demoted id=%s to pending (interrupted)", tostring(id))
    end
  end

  local _, changes = guard("reconcile", function() return index_json.reconcile(index) end) or {}
  for _, change in ipairs(changes or {}) do log("reconcile %s", change) end
  if J._indexStatus ~= "ok" or #(changes or {}) > 0 then
    guard("index_json.save", function() return index_json.save(index) end)
  end

  -- 6. the gate
  local gate = entitlement.new{}
  J._entitlement = gate
  gate:attachIndex(index)
  guard("entitlement", function()
    return gate:init{
      target = cfg.target,
      targetTable = cfg.targetTable,
      salt = options.salt,
    }
  end)
  if gate:reconcile() then
    guard("index_json.save", function() return index_json.save(index) end)
  end

  -- 7. the grid's data, plus the canary that proves the store shim works
  J._stores = stores.new{}
  local canary = guard("canary", function() return { stores.canary() } end) or { false }
  if canary[1] then
    log("stores canary=ok")
  else
    log("stores canary=FAILED value=%s — the setTimeout shim is not doing its job",
      tostring(canary[2]))
  end
  J._stores:setIndex(index, { entitled = gate:entitled() })

  local ui = require("custom.journey.ui")
  local px, py, pw, ph = ui.plate()
  log("boot safe=%sx%s at %s,%s · actual=%sx%s at %s,%s · plate=%.0fx%.0f at %.0f,%.0f",
    tostring(display.safeActualContentWidth), tostring(display.safeActualContentHeight),
    tostring(display.safeScreenOriginX), tostring(display.safeScreenOriginY),
    tostring(display.actualContentWidth), tostring(display.actualContentHeight),
    tostring(display.screenOriginX), tostring(display.screenOriginY), pw, ph, px, py)
  log("boot schema=%d entries=%d entitled=%s catalog=%s journeys=%d target=%s provider=%s mediaToken=%s",
    J.SCHEMA, catalog.completeCount(index), tostring(gate:entitled()), "pending",
    #catalog.journeys(index), cfg.target, gate:providerName(), tostring(cfg.mediaToken))

  -- the viewer owns the native surfaces, so rotation is its problem — destroy + recreate, never a
  -- resize (KNOWN-ISSUES §3). One listener for the app, not one per page.
  Runtime:addEventListener("orientation", function()
    guard("orientation", function() return require("custom.journey.viewer").onOrientation() end)
  end)

  -- 8. the network, one frame later so boot never waits on it
  timer.performWithDelay(0, function() guard("sync", function() return J.sync() end) end)
  return J
end

-- ------------------------------------------------------------------ sync

function J.sync(callback)
  if J._disabled or not J._config or not J._index then
    if callback then callback(false, "disabled") end
    return
  end
  local index = J._index
  local cfg = J._config
  local client = J._remote or remote.new{}
  J._remote = client

  client:fetchCatalog({ url = cfg.catalogUrl, etag = index.catalog.etag,
    timeoutMs = cfg.limits.catalogTimeoutMs }, function(ok, fetched, etag, err)
    if not ok then
      log("catalog=error reason=%s detail=%s", tostring(etag), tostring(err))
      if callback then callback(false, etag) end
      return
    end
    if etag == "not_modified" then
      log("catalog=not_modified etag=%s", tostring(index.catalog.etag))
      if callback then callback(true, "not_modified") end
      return
    end
    index.catalog = catalog.merge(index.catalog, {
      sets = fetched.sets,
      journeys = fetched.journeys,
      latest = fetched.latest,
      langs = fetched.langs,
      baseUrl = fetched.baseUrl,
      etag = etag,
      fetchedAt = paths.stamp(),
    })
    -- a v1 install's downloads are keyed by bare date: re-key them now that the sets exist
    local moved = index_json.migrateKeys(index, catalog)
    for _, move in ipairs(moved) do log("download re-keyed %s", move) end
    index_json.save(index)
    J._stores:setIndex(index, { entitled = J:entitled() })
    log("catalog=fetched sets=%d journeys=%d latest=%s", #catalog.rawSets(index),
      #catalog.journeys(index), tostring(index.catalog.latest))
    -- first run: read in the device's language if the catalog has it (issue #6). Persisted once, so a
    -- later choice in the dropdown is never overwritten.
    if not (index.ui and index.ui.lang) then
      local device = "en"
      local okPref, pref = pcall(function()
        return system.getPreference and system.getPreference("locale", "language")
      end)
      if okPref and type(pref) == "string" then device = pref:sub(1, 2):lower() end
      local chosen = "en"
      for _, lang in ipairs(catalog.langs(index)) do
        if lang == device then chosen = lang end
      end
      catalog.setLang(index, chosen)
      index_json.save(index)
      log("language=%s (device %s, catalog %s)", chosen, device,
        table.concat(catalog.langs(index), ","))
    end
    J.prefetchThumbs()
    if J._onCatalog then J._onCatalog(index.catalog) end
    if callback then callback(true, "fetched") end
  end)
end

function J.onCatalog(fn) J._onCatalog = fn end

--- R-54: thumbnails are public shop-window content, so they are fetched for every entry the catalog
--- lists — locked ones included — the moment the catalog is known. A card without artwork falls back
--- to a date block, which is the *loss* case, not the normal one.
function J.prefetchThumbs()
  local index = J._index
  if not index or not J._config then return end
  local client = J._remote or remote.new{}
  J._remote = client
  local pending = {}
  for _, entry in ipairs(catalog.journeys(index)) do
    local thumb = entry.files and entry.files.thumb
    if thumb and thumb.path then
      pending[#pending + 1] = { id = entry.id, url = (J._config.apiBase or "") .. "/" .. thumb.path }
    end
  end
  local function nextThumb(position)
    local item = pending[position]
    if not item then return end
    client:fetchThumb({ id = item.id, url = item.url }, function(ok, info, note)
      if ok and info then
        index_json.setThumb(index, item.id, {
          name = info.name, bytes = tonumber(info.bytes) or 0, fetchedAt = paths.stamp(),
        })
        index_json.save(index)
        if J._stores then J._stores:setIndex(index, { entitled = J:entitled() }) end
      else
        log("thumb id=%s skipped note=%s", item.id, tostring(note))
      end
      nextThumb(position + 1)
    end)
  end
  nextThumb(1)
end

-- ------------------------------------------------------------------ verbs the UI will use

--- One downloader for the process: its queue, its current transfer and its paused id are the
--- app's single lane (R-13). Building a new one per call silently made every download concurrent.
function J.downloader()
  J._downloader = J._downloader or require("custom.journey.downloader").new{ journey = J }
  return J._downloader
end

function J.download(id, callback)
  return J:downloader():enqueue(id, callback)
end

function J.delete(id, callback)
  return J:downloader():delete(id, callback)
end

function J.pause() return J:downloader():pause() end
function J.resume() return J:downloader():resume() end
function J.cancelTransfers() return J:downloader():cancelAll() end
function J.transfer() return J:downloader():state() end

return J
