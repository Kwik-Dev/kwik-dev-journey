-- tests/catalog_spec.lua — listing, latest, staleness and the card model (design §7.2).

local catalog = require("custom.journey.catalog")

local function entry(id, options)
  options = options or {}
  return {
    id = id,
    date = options.date or id,
    title = options.title or ("Title " .. id),
    subtitle = options.subtitle or "",
    free = options.free == true,
    durationSec = options.durationSec,
    files = options.files or {
      html = { path = "journeys/" .. id .. "/journey.html", bytes = 100, sha256 = "a" },
      mp4 = { path = "journeys/" .. id .. "/journey.mp4", bytes = 1000, sha256 = "b" },
      thumb = { path = "thumbs/" .. id .. ".jpg", bytes = 10, sha256 = "c" },
    },
  }
end

local function index(journeys, downloads, options)
  options = options or {}
  return {
    catalog = { latest = options.latest or (journeys[1] and journeys[1].id), journeys = journeys },
    downloads = downloads or {},
    entitlement = { active = options.entitled == true },
  }
end

return {
  ["merge keeps the previous etag when the server sends none"] = function(t)
    local merged = catalog.merge({ etag = 'W/"1"', journeys = { entry("2026-01-01") } },
      { journeys = { entry("2026-02-01") }, latest = "2026-02-01" })
    t.eq(merged.etag, 'W/"1"')
    t.eq(merged.latest, "2026-02-01")
    t.eq(#merged.journeys, 1)
    t.eq(merged.journeys[1].id, "2026-02-01")
  end,

  ["latest and find"] = function(t)
    local idx = index({ entry("2026-02-01"), entry("2026-01-01") })
    t.eq(catalog.latestId(idx), "2026-02-01")
    t.eq(catalog.isLatest(idx, "2026-02-01"), true)
    t.eq(catalog.isLatest(idx, "2026-01-01"), false)
    t.eq(catalog.find(idx, "2026-01-01").title, "Title 2026-01-01")
    t.is_nil(catalog.find(idx, "2020-01-01"))
  end,

  ["an empty catalog lists nothing and has no latest"] = function(t)
    local idx = { catalog = { journeys = {} }, downloads = {} }
    t.eq(#catalog.rows(idx), 0)
    t.is_nil(catalog.latestId(idx))
    t.is_nil(catalog.newestComplete(idx))
    t.eq(catalog.completeCount(idx), 0)
  end,

  ["one complete entry is complete"] = function(t)
    local e = entry("2026-01-01")
    local idx = index({ e }, { ["2026-01-01"] = { id = "2026-01-01", status = "complete", files = {
      html = { bytes = 100, sha256 = "a" }, mp4 = { bytes = 1000, sha256 = "b" } } } })
    local rows = catalog.rows(idx, { entitled = true })
    t.eq(rows[1].state, "complete")
    t.eq(rows[1].bytes, 1000)
    t.eq(rows[1].thumbPath, "thumbs/2026-01-01.jpg")
  end,

  ["a duplicate date is ordered by id, not by date"] = function(t)
    local idx = index({ entry("2026-01-01-2", { date = "2026-01-01" }), entry("2026-01-01") },
      {}, { latest = "2026-01-01-2" })
    local rows = catalog.rows(idx, {})
    t.eq(#rows, 2)
    t.eq(rows[1].id, "2026-01-01-2")
    t.eq(rows[2].id, "2026-01-01")
  end,

  ["a newer latest is the one the catalog names"] = function(t)
    local idx = index({ entry("2026-03-01"), entry("2026-02-01") }, {}, { latest = "2026-02-01" })
    t.eq(catalog.latestId(idx), "2026-02-01")
    t.eq(catalog.rows(idx, {})[1].latest, false)
    t.eq(catalog.rows(idx, {})[2].latest, true)
  end,

  ["a stale entry is complete but disagrees with the catalog"] = function(t)
    local e = entry("2026-01-01")
    local idx = index({ e }, { ["2026-01-01"] = { id = "2026-01-01", status = "complete",
      files = { html = { bytes = 100, sha256 = "CHANGED" }, mp4 = { bytes = 1000, sha256 = "b" } } } })
    t.eq(catalog.isStale(e, idx.downloads["2026-01-01"]), true)
    t.eq(catalog.rows(idx, { entitled = true })[1].state, "stale")
  end,

  ["locked until entitled, except latest"] = function(t)
    local idx = index({ entry("2026-02-01", { free = true }), entry("2026-01-01") })
    local rows = catalog.rows(idx, { entitled = false })
    t.eq(rows[1].state, "available")
    t.eq(rows[2].state, "locked")
    local entitled = catalog.rows(idx, { entitled = true })
    t.eq(entitled[2].state, "available")
  end,

  ["queued, downloading and failed come from the queue and the record"] = function(t)
    local idx = index({ entry("2026-03-01"), entry("2026-02-01"), entry("2026-01-01") }, {
      ["2026-02-01"] = { id = "2026-02-01", status = "downloading", bytesDownloaded = 400, files = {} },
      ["2026-01-01"] = { id = "2026-01-01", status = "failed", lastError = "network", files = {} },
    })
    local rows = catalog.rows(idx, { entitled = true, queue = { ["2026-03-01"] = true },
      progress = { ["2026-02-01"] = 0.4 } })
    t.eq(rows[1].state, "queued")
    t.eq(rows[2].state, "downloading")
    t.eq(rows[2].progress, 0.4)
    t.eq(rows[2].downloadedBytes, 400)
    t.eq(rows[3].state, "failed")
    t.eq(rows[3].error, "network")
  end,

  ["a pending record is available, not locked"] = function(t)
    local idx = index({ entry("2026-01-01") }, {
      ["2026-01-01"] = { id = "2026-01-01", status = "pending", files = {} } })
    t.eq(catalog.rows(idx, { entitled = false })[1].state, "available")
  end,

  ["newestComplete ignores partial folders"] = function(t)
    local idx = index({}, {
      ["2026-01-01"] = { id = "2026-01-01", date = "2026-01-01", status = "complete" },
      ["2026-02-01"] = { id = "2026-02-01", date = "2026-02-01", status = "partial" },
    })
    t.eq(catalog.newestComplete(idx), "2026-01-01")
    t.eq(catalog.completeCount(idx), 1)
  end,

  ["diffRows reports only what moved"] = function(t)
    local before = { { id = "a", state = "available", progress = 0, title = "A" },
                     { id = "b", state = "locked", progress = 0, title = "B" } }
    local after = { { id = "a", state = "downloading", progress = 0.5, title = "A" },
                    { id = "b", state = "locked", progress = 0, title = "B" } }
    local changed = catalog.diffRows(before, after)
    t.eq(#changed, 1)
    t.eq(changed[1].id, "a")
  end,
}
