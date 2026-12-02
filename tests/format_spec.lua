-- tests/format_spec.lua — the copy the cards and the footer show.

local format = require("custom.journey.format")

return {
  ["bytes uses decimal units"] = function(t)
    t.eq(format.bytes(999), "999 B")
    t.eq(format.bytes(28560), "29 kB")
    t.eq(format.bytes(33745669), "33.7 MB")
    t.eq(format.bytes(2100000000), "2.10 GB")
    t.eq(format.bytes(nil), "0 B")
  end,

  ["date renders an ISO day"] = function(t)
    t.eq(format.date("2026-12-01"), "1 Dec 2026")
    t.eq(format.date("2026-01-31"), "31 Jan 2026")
  end,

  ["date passes anything it does not understand through"] = function(t)
    t.eq(format.date("2026-13-01"), "2026-13-01")
    t.eq(format.date("nonsense"), "nonsense")
    t.eq(format.date(nil), "")
  end,

  ["duration is m:ss or h:mm:ss"] = function(t)
    t.eq(format.duration(93), "1:33")
    t.eq(format.duration(3725), "1:02:05")
    t.eq(format.duration(0), "")
    t.eq(format.duration(nil), "")
  end,

  ["count is singular at one"] = function(t)
    t.eq(format.count(1, "journey"), "1 journey")
    t.eq(format.count(3, "journey"), "3 journeys")
    t.eq(format.count(0, "journey"), "0 journeys")
  end,

  ["percent is clamped"] = function(t)
    t.eq(format.percent(0.424), "42%")
    t.eq(format.percent(1.4), "100%")
    t.eq(format.percent(-1), "0%")
  end,
}
