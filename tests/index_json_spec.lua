-- tests/index_json_spec.lua — the record that must never lie.

local paths = require("custom.journey.paths")
local index_json = require("custom.journey.index_json")
local fakefs = require("tests.fakefs")

local function fresh()
  local fake = fakefs.new()
  paths.setDeps(fake.deps)
  return fake
end

local function meta_body(id, bytes)
  return json.encode({
    schemaVersion = 1,
    id = id,
    date = id,
    title = "Title of " .. id,
    publishedAt = "2026-12-01T00:00:00Z",
    language = "en",
    free = false,
    tags = {},
    files = { html = { bytes = bytes, sha256 = string.rep("a", 64) } },
  })
end

return {
  ["a missing file is a fresh start, not an error"] = function(t)
    fresh()
    local index, status = index_json.load()
    t.eq(status, "fresh")
    t.eq(index.schemaVersion, 1)
    t.eq(index.entitlement.active, false)
    t.deep_eq(index.downloads, {})
    t.deep_eq(index.catalog.journeys, {})
  end,

  ["save then load round-trips"] = function(t)
    local fake = fresh()
    local index = index_json.empty()
    index.downloads["2026-12-01"] = { id = "2026-12-01", status = "complete", title = "T" }
    index.entitlement.active = true
    t.ok(index_json.save(index), "save")
    local loaded, status = index_json.load()
    t.eq(status, "ok")
    t.eq(loaded.downloads["2026-12-01"].status, "complete")
    t.eq(loaded.entitlement.active, true)
    t.eq(fake.has("index.json.tmp"), false)   -- the temp never survives a successful save
  end,

  ["a corrupt file is quarantined and rebuilt"] = function(t)
    local fake = fresh()
    fake.put("index.json", "{ this is not json")
    local index, status, note = index_json.load()
    t.eq(status, "rebuilt")
    t.contains(note, "not JSON")
    t.eq(fake.has("index.json.bad"), true)
    t.eq(fake.file("index.json.bad"), "{ this is not json")
    t.eq(index.entitlement.active, false)
  end,

  ["an unknown schema is read-only, never rebuilt over"] = function(t)
    local fake = fresh()
    fake.put("index.json", json.encode({ schemaVersion = 2, downloads = { ["2026-12-01"] = { id = "2026-12-01", status = "complete" } } }))
    local index, status, note = index_json.load()
    t.eq(status, "unsupported")
    t.contains(note, "schema 2")
    t.eq(index.downloads["2026-12-01"].status, "complete")
    t.eq(fake.has("index.json.bad"), false)
  end,

  ["a save is a rename, so the old record survives a kill"] = function(t)
    fresh()
    local index = index_json.empty()
    index.downloads["2026-12-01"] = { id = "2026-12-01", status = "complete" }
    index_json.save(index)

    local real_rename = paths.rename
    paths.rename = function() return nil, "simulated crash" end      -- die between write and rename
    local broken = index_json.empty()
    broken.downloads["2027-01-01"] = { id = "2027-01-01", status = "complete" }
    local ok = index_json.save(broken)
    paths.rename = real_rename

    t.is_nil(ok)
    local loaded = index_json.load()
    t.ok(loaded.downloads["2026-12-01"], "the previous record is intact")
    t.is_nil(loaded.downloads["2027-01-01"])
  end,

  ["reconcile adopts a folder the record forgot"] = function(t)
    local fake = fresh()
    fake.put("journeys/2026-12-01/meta.json", meta_body("2026-12-01", 4))
    fake.put("journeys/2026-12-01/journey.html", "html")   -- 4 bytes, matches meta
    local index = index_json.empty()
    local changes
    index, changes = index_json.reconcile(index)
    t.eq(index.downloads["2026-12-01"].status, "complete")
    t.eq(index.downloads["2026-12-01"].source, "recovered")
    t.eq(#changes, 1)
    t.contains(changes[1], "adopted")
  end,

  ["reconcile adopts a half-downloaded folder as partial"] = function(t)
    local fake = fresh()
    fake.put("journeys/2026-12-01/meta.json", meta_body("2026-12-01", 999))
    fake.put("journeys/2026-12-01/journey.html", "short")
    local index = index_json.reconcile(index_json.empty())
    t.eq(index.downloads["2026-12-01"].status, "partial")
    t.contains(index.downloads["2026-12-01"].lastError, "size mismatch")
  end,

  ["reconcile demotes a record whose files are gone"] = function(t)
    fresh()
    local index = index_json.empty()
    index.downloads["2026-12-01"] = { id = "2026-12-01", status = "complete", files = {} }
    local changes
    index, changes = index_json.reconcile(index)
    t.eq(index.downloads["2026-12-01"].status, "partial")
    t.eq(index.downloads["2026-12-01"].lastError, "files are gone")
    t.contains(changes[1], "demoted")
  end,

  ["a folder without meta.json is ignored, not adopted"] = function(t)
    local fake = fresh()
    fake.put("journeys/2026-12-01/journey.html", "html")
    local index = index_json.reconcile(index_json.empty())
    t.is_nil(index.downloads["2026-12-01"])
  end,

  ["setEntitlement reports a real change only once"] = function(t)
    fresh()
    local index = index_json.empty()
    local _, changed = index_json.setEntitlement(index, { provider = "apple", active = true })
    t.eq(changed, true)
    t.eq(index.entitlement.state, "GRANTED")
    t.eq(index.entitlement.active, true)
    local _, again = index_json.setEntitlement(index, { provider = "apple", active = true })
    t.eq(again, false)
    local _, revoked = index_json.setEntitlement(index, { provider = "apple", active = false })
    t.eq(revoked, true)
    t.eq(index.entitlement.state, "NOT_GRANTED")
  end,
}
