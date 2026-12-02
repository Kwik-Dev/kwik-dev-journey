-- tests/paths_spec.lua — the filesystem half, against an in-memory Application Support.

local paths = require("custom.journey.paths")
local fakefs = require("tests.fakefs")

local function withFake()
  local fake = fakefs.new()
  paths.setDeps(fake.deps)
  return fake
end

return {
  ["join collapses stray slashes"] = function(t)
    t.eq(paths.join("journeys", "2026-12-01"), "journeys/2026-12-01")
    t.eq(paths.join("journeys/", "/2026-12-01/", "journey.mp4"), "journeys/2026-12-01/journey.mp4")
    t.eq(paths.join("journeys", nil, "a"), "journeys/a")
    t.eq(paths.join(), "")
  end,

  ["role names match the design"] = function(t)
    t.eq(paths.rolePath("2026-12-01", "html"), "journeys/2026-12-01/journey.html")
    t.eq(paths.rolePath("2026-12-01", "mp4"), "journeys/2026-12-01/journey.mp4")
    t.eq(paths.rolePath("2026-12-01", "meta"), "journeys/2026-12-01/meta.json")
    t.eq(paths.thumbnail("2026-12-01"), "thumbs/2026-12-01.jpg")
    t.eq(paths.partial("journeys/2026-12-01/journey.mp4"), "journeys/2026-12-01/journey.mp4.part")
  end,

  ["write creates the parents and read gets the same bytes"] = function(t)
    local fake = withFake()
    t.eq(paths.exists("journeys/2026-12-01/journey.html"), false)
    t.ok(paths.write("journeys/2026-12-01/journey.html", "<html>hello</html>"), "write")
    t.eq(paths.read("journeys/2026-12-01/journey.html"), "<html>hello</html>")
    t.eq(paths.size("journeys/2026-12-01/journey.html"), 18)
    t.eq(paths.exists("journeys/2026-12-01/journey.html"), true)
    t.ok(fake.has("journeys/2026-12-01/journey.html"), "landed under Application Support")
  end,

  ["write into a file used as a directory is refused"] = function(t)
    withFake()
    paths.write("journeys", "not a directory")
    local ok, err = paths.mkdir("journeys/sub")
    t.eq(ok, nil)
    t.contains(err, "not a directory")
  end,

  ["rename is the commit step"] = function(t)
    withFake()
    paths.write("journeys/2026-12-01/journey.mp4.part", "bytes")
    t.ok(paths.rename("journeys/2026-12-01/journey.mp4.part", "journeys/2026-12-01/journey.mp4"), "rename")
    t.eq(paths.exists("journeys/2026-12-01/journey.mp4.part"), false)
    t.eq(paths.read("journeys/2026-12-01/journey.mp4"), "bytes")
  end,

  ["rename falls back to copy when os.rename refuses"] = function(t)
    local fake = withFake()
    paths.write("a.txt", "payload")
    fake.deps.os.rename = function() return nil, "EXDEV", 18 end
    t.ok(paths.rename("a.txt", "b.txt"), "copy fallback")
    t.eq(paths.read("b.txt"), "payload")
    t.eq(paths.exists("a.txt"), false)
  end,

  ["remove is idempotent"] = function(t)
    withFake()
    paths.write("gone.txt", "x")
    t.ok(paths.remove("gone.txt"), "removed")
    t.ok(paths.remove("gone.txt"), "removing again is not an error")
  end,

  ["list returns sorted names without dot entries"] = function(t)
    withFake()
    paths.write("journeys/2026-12-01/meta.json", "{}")
    paths.write("journeys/2026-01-01/meta.json", "{}")
    t.deep_eq(paths.list("journeys"), { "2026-01-01", "2026-12-01" })
    t.deep_eq(paths.list("nope"), {})
  end,

  ["isDir distinguishes a folder from a file"] = function(t)
    withFake()
    paths.write("journeys/2026-12-01/meta.json", "{}")
    t.eq(paths.isDir("journeys/2026-12-01"), true)
    t.eq(paths.isDir("journeys/2026-12-01/meta.json"), false)
    t.eq(paths.isDir("journeys/2026-12-02"), false)
  end,

  ["reads that cannot open say so instead of erroring"] = function(t)
    withFake()
    local body, err = paths.read("nothing.json")
    t.is_nil(body)
    t.contains(err, "open failed")
    t.is_nil(paths.size("nothing.json"))
  end,
}
