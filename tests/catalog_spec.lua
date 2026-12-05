-- tests/catalog_spec.lua — sets, listing, latest, staleness and the card model (design §7.2, #5, #6).

local catalog = require("custom.journey.catalog")

-- The app keys everything local by `<set>__<language>__<date>[-n]`; the catalog keeps the date id.
local function k(id, set, lang) return (set or "main") .. "__" .. (lang or "en") .. "__" .. id end

local function entry(id, options)
  options = options or {}
  return {
    id = id,
    date = options.date or id,
    title = options.title or ("Title " .. id),
    subtitle = options.subtitle or "",
    language = options.language or "en",
    free = options.free == true,
    durationSec = options.durationSec,
    files = options.files or {
      html = { path = "journeys/x/" .. id .. "/journey.html", bytes = 100, sha256 = "a" },
      mp4 = { path = "journeys/x/" .. id .. "/journey.mp4", bytes = 1000, sha256 = "b" },
      thumb = { path = "thumbs/x/" .. id .. ".jpg", bytes = 10, sha256 = "c" },
    },
  }
end

local function set(id, journeys, options)
  options = options or {}
  return {
    id = id,
    abbr = options.abbr or string.upper(id:sub(1, 2)),
    title = options.title or ("Set " .. id),
    latest = options.latest or (journeys[1] and journeys[1].id),
    journeys = journeys,
  }
end

local function index(sets, downloads, options)
  options = options or {}
  if type(sets) ~= "table" or sets[1] == nil or sets[1].journeys == nil then
    sets = { set("main", sets, { latest = options.latest }) }
  end
  return {
    catalog = { schemaVersion = 2, sets = sets },
    downloads = downloads or {},
    entitlement = { active = options.entitled == true },
    ui = options.ui,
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

  ["a v1 flat catalog is one anonymous set"] = function(t)
    local idx = { catalog = { latest = "2026-01-01", journeys = { entry("2026-01-01") } },
      downloads = {}, ui = {} }
    t.eq(#catalog.rawSets(idx), 1)
    t.eq(catalog.rawSets(idx)[1].id, "main")
    t.eq(#catalog.rows(idx, {}), 1)
    t.eq(catalog.rows(idx, {})[1].id, k("2026-01-01"))
  end,

  ["merge keeps sets and drops the flat list"] = function(t)
    local merged = catalog.merge({ etag = 'W/"1"', sets = { set("cloud", {}) } },
      { sets = { set("cloud", { entry("2026-02-01") }) }, langs = { "en" } })
    t.eq(merged.etag, 'W/"1"')
    t.eq(merged.journeys, nil)
    t.eq(#catalog.journeys({ catalog = merged }), 1)
  end,

  ["latest and find"] = function(t)
    local idx = index({ entry("2026-02-01"), entry("2026-01-01") })
    t.eq(catalog.latestId(idx), k("2026-02-01"))
    t.eq(catalog.isLatest(idx, k("2026-02-01")), true)
    t.eq(catalog.isLatest(idx, k("2026-01-01")), false)
    t.eq(catalog.find(idx, k("2026-01-01")).title, "Title 2026-01-01")
    -- a bare date still resolves when it is unambiguous
    t.eq(catalog.find(idx, "2026-01-01").title, "Title 2026-01-01")
    t.is_nil(catalog.find(idx, "2020-01-01"))
  end,

  ["a bare date is ambiguous across sets"] = function(t)
    local idx = index({
      set("cloud", { entry("2026-01-01") }),
      set("tutorial", { entry("2026-01-01") }),
    })
    t.is_nil(catalog.find(idx, "2026-01-01"))
    t.eq(catalog.find(idx, "cloud__en__2026-01-01").set, "cloud")
  end,

  ["an empty catalog lists nothing and has no latest"] = function(t)
    local idx = { catalog = { sets = {} }, downloads = {} }
    t.eq(#catalog.rows(idx), 0)
    t.is_nil(catalog.latestId(idx))
    t.is_nil(catalog.newestComplete(idx))
    t.eq(catalog.completeCount(idx), 0)
    t.eq(catalog.activeSet(idx), nil)
  end,

  ["one complete entry is complete"] = function(t)
    local e = entry("2026-01-01")
    local idx = index({ e }, { [k("2026-01-01")] = { id = k("2026-01-01"), status = "complete",
      files = { html = { bytes = 100, sha256 = "a" }, mp4 = { bytes = 1000, sha256 = "b" } } } })
    local rows = catalog.rows(idx, { entitled = true })
    t.eq(rows[1].state, "complete")
    t.eq(rows[1].bytes, 1000)
    t.eq(rows[1].thumbPath, "thumbs/x/2026-01-01.jpg")
  end,

  ["a duplicate date is ordered by id, not by date"] = function(t)
    local idx = index({ entry("2026-01-01-2", { date = "2026-01-01" }), entry("2026-01-01") },
      {}, { latest = "2026-01-01-2" })
    local rows = catalog.rows(idx, {})
    t.eq(#rows, 2)
    t.eq(rows[1].id, k("2026-01-01-2"))
    t.eq(rows[2].id, k("2026-01-01"))
  end,

  ["a newer latest is the one the catalog names"] = function(t)
    local idx = index({ entry("2026-03-01"), entry("2026-02-01") }, {}, { latest = "2026-02-01" })
    t.eq(catalog.latestId(idx), k("2026-02-01"))
    t.eq(catalog.rows(idx, {})[1].latest, false)
    t.eq(catalog.rows(idx, {})[2].latest, true)
  end,

  ["a stale entry is complete but disagrees with the catalog"] = function(t)
    local e = entry("2026-01-01")
    local idx = index({ e }, { [k("2026-01-01")] = { id = k("2026-01-01"), status = "complete",
      files = { html = { bytes = 100, sha256 = "CHANGED" }, mp4 = { bytes = 1000, sha256 = "b" } } } })
    t.eq(catalog.isStale(e, idx.downloads[k("2026-01-01")]), true)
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
      [k("2026-02-01")] = { id = k("2026-02-01"), status = "downloading", bytesDownloaded = 400,
        files = {} },
      [k("2026-01-01")] = { id = k("2026-01-01"), status = "failed", lastError = "network",
        files = {} },
    })
    local rows = catalog.rows(idx, { entitled = true, queue = { [k("2026-03-01")] = true },
      progress = { [k("2026-02-01")] = 0.4 } })
    t.eq(rows[1].state, "queued")
    t.eq(rows[2].state, "downloading")
    t.eq(rows[2].progress, 0.4)
    t.eq(rows[2].downloadedBytes, 400)
    t.eq(rows[3].state, "failed")
    t.eq(rows[3].error, "network")
  end,

  ["a pending record is available, not locked"] = function(t)
    local idx = index({ entry("2026-01-01") }, {
      [k("2026-01-01")] = { id = k("2026-01-01"), status = "pending", files = {} } })
    t.eq(catalog.rows(idx, { entitled = false })[1].state, "available")
  end,

  ["newestComplete ignores partial folders"] = function(t)
    local idx = index({ entry("2026-02-01") }, {
      [k("2026-01-01")] = { id = k("2026-01-01"), date = "2026-01-01", status = "complete" },
      [k("2026-02-01")] = { id = k("2026-02-01"), date = "2026-02-01", status = "partial" },
    })
    t.eq(catalog.newestComplete(idx), k("2026-01-01"))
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

  -- ---------------------------------------------------------------- sets (issue #5)

  ["rows are filtered by the active set"] = function(t)
    local idx = index({
      set("cloud", { entry("2026-02-01") }, { abbr = "CS", title = "Cloud sandbox" }),
      set("tutorial", { entry("2026-01-01") }, { abbr = "TW", title = "Tutorials" }),
    })
    t.eq(catalog.activeSet(idx), "cloud")
    local rows = catalog.rows(idx, {})
    t.eq(#rows, 1)
    t.eq(rows[1].set, "cloud")
    t.eq(rows[1].setTitle, "Cloud sandbox")
    t.eq(catalog.setActiveSet(idx, "tutorial"), true)
    t.eq(catalog.rows(idx, {})[1].id, k("2026-01-01", "tutorial"))
  end,

  ["latest is resolved inside the active set"] = function(t)
    local idx = index({
      set("cloud", { entry("2026-02-01", { free = true }) }),
      set("tutorial", { entry("2026-01-01", { free = true }) }),
    })
    t.eq(catalog.latestId(idx), k("2026-02-01", "cloud"))
    catalog.setActiveSet(idx, "tutorial")
    t.eq(catalog.latestId(idx), k("2026-01-01", "tutorial"))
  end,

  ["the bar lists authored sets, in the saved order, with NEW per set"] = function(t)
    local idx = index({
      set("cloud", { entry("2026-02-01") }),
      set("tutorial", { entry("2026-01-01") }),
      set("empty", {}),
    }, {
      [k("2026-02-01", "cloud")] = { id = k("2026-02-01", "cloud"), status = "complete", files = {} },
    })
    local bar = catalog.barSets(idx)
    t.eq(#bar, 3)
    t.eq(bar[1].id, "cloud")
    t.eq(bar[1].isNew, false)          -- latest is on disk
    t.eq(bar[2].isNew, true)           -- nothing downloaded yet
    t.eq(bar[3].isNew, false)          -- an empty set has no latest to advertise
    catalog.setOrder(idx, { "tutorial", "cloud" })
    t.eq(catalog.barSets(idx)[1].id, "tutorial")
    catalog.setShown(idx, { "empty" })
    bar = catalog.barSets(idx)
    t.eq(#bar, 1)
    t.eq(bar[1].id, "empty")
    catalog.setShown(idx, {})
    t.eq(#catalog.barSets(idx), 3)
  end,

  ["hiding a set removes it from the bar, even the active one"] = function(t)
    local idx = index({ set("cloud", { entry("2026-01-01") }), set("tutorial", {}) })
    catalog.setActiveSet(idx, "cloud")
    catalog.setShown(idx, { "tutorial" })
    local bar = catalog.barSets(idx)
    t.eq(#bar, 1)
    t.eq(bar[1].id, "tutorial")
    -- the rows still follow the selected set: hiding a chip never changes what is being read
    t.eq(#catalog.rows(idx, {}), 1)
    t.eq(catalog.rows(idx, {})[1].set, "cloud")
  end,

  ["busyCount sees a running transfer and a waiting queue"] = function(t)
    local idx = index({ set("cloud", { entry("2026-01-01") }) }, {
      [k("2026-01-01")] = { id = k("2026-01-01"), status = "downloading", files = {} },
    })
    t.eq(catalog.busyCount(idx), 1)
    local empty = index({ set("cloud", {}) })
    t.eq(catalog.busyCount(empty, { queue = { a = true, b = true } }), 2)
  end,

  -- ---------------------------------------------------------------- languages (issue #6)

  ["rows are filtered by the selected language, and only that"] = function(t)
    local idx = index({ set("cloud", {
      entry("2026-01-01", { language = "en" }),
      entry("2026-01-01", { language = "ja" }),
      entry("2026-01-02", { language = "en" }),
    }) })
    t.eq(#catalog.rows(idx, {}), 2)
    t.eq(catalog.langs(idx)[1], "en")
    t.eq(catalog.langs(idx)[2], "ja")
    catalog.setLang(idx, "ja")
    local rows = catalog.rows(idx, {})
    t.eq(#rows, 1)
    t.eq(rows[1].language, "ja")
    t.eq(rows[1].id, k("2026-01-01", "cloud", "ja"))
  end,

  ["latest is per language: an untranslated latest does not bind"] = function(t)
    local idx = index({ set("cloud", {
      entry("2026-02-01", { language = "en" }),
      entry("2026-01-01", { language = "ja" }),
    }) })
    t.eq(catalog.latestId(idx), k("2026-02-01", "cloud", "en"))
    catalog.setLang(idx, "ja")
    t.is_nil(catalog.latestId(idx))
    t.eq(catalog.newestComplete(idx), nil)
  end,

  ["newestComplete stays inside the active set"] = function(t)
    local idx = index({
      set("cloud", { entry("2026-01-01") }),
      set("tutorial", { entry("2026-02-01") }),
    }, {
      [k("2026-01-01", "cloud")] = { id = k("2026-01-01", "cloud"), date = "2026-01-01",
        status = "complete" },
      [k("2026-02-01", "tutorial")] = { id = k("2026-02-01", "tutorial"), date = "2026-02-01",
        status = "complete" },
    })
    t.eq(catalog.newestComplete(idx), k("2026-01-01", "cloud"))
    catalog.setActiveSet(idx, "tutorial")
    t.eq(catalog.newestComplete(idx), k("2026-02-01", "tutorial"))
  end,
  ["an HTML-only journey (a daily journal) has no movie and still models as a row"] = function(t)
    -- Scripts/journey_daily.py publishes a day's real commits as a page with no MP4, so every
    -- consumer has to survive a `files` table that has no `mp4` role: the archive's size and
    -- duration, the latest page's slots, the downloader's role walk.
    local journal = set("journal", {
      entry("2026-12-05", {
        title = "Daily journal · 2026-12-05",
        free = true,
        files = {
          html = { path = "journeys/journal/en/2026-12-05/journey.html", bytes = 6422, sha256 = "d" },
        },
      }),
    }, { abbr = "JR", title = "Daily journal" })
    local idx = index({ journal }, {})
    local rows = catalog.rows(idx)
    t.eq(#rows, 1, "one row")
    t.eq(rows[1].bytes, 0, "no movie, so nothing to size")
    t.is_nil(rows[1].durationSec, "and no duration to print")
    t.eq(rows[1].title, "Daily journal · 2026-12-05", "the title still reads")
    t.eq(catalog.latestId(idx), k("2026-12-05", "journal", "en"), "still the set's latest")
  end,

}
