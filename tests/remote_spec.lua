-- tests/remote_spec.lua — what a transfer's *outcome* is, as opposed to what bytes arrived.
--
-- The case this file exists for: Solar2D's `network.download` reports an HTTP error status as an
-- ordinary `phase=ended` with `isError=false` and no `total`, so the store used to take a 403's
-- 9-byte "forbidden" body as a finished transfer, try to commit it, and report `note=commit`
-- (KNOWN-ISSUES §32). Every assertion below is about the note the caller gets, because that note is
-- what `index.json → lastError` and the support log carry.

local paths = require("custom.journey.paths")
local fakefs = require("tests.fakefs")

local remote = require("custom.journey.remote")

--- A scripted `network.download`: `before(filename)` runs first (it is what the runtime does — the
--- file exists when the event fires), then the event list is delivered, immediately.
local function scriptedNetwork(events, before)
  local calls = {}
  return {
    calls = calls,
    download = function(url, method, listener, filename, baseDirectory, headers)
      calls[#calls + 1] = { url = url, filename = filename, baseDirectory = baseDirectory }
      if before then before(filename) end
      for _, event in ipairs(events) do listener(event) end
      return true
    end,
    cancel = function() end,
    request = function() return true end,
  }
end

local function install(network)
  local fake = fakefs.new()
  paths.setDeps(fake.deps)
  _G.system = { ApplicationSupportDirectory = "APPSUPPORT" }
  return fake, remote.new{ network = network, json = require("json") }
end

local function ended(status, extra)
  local event = { phase = "ended", status = status, isError = false }
  for key, value in pairs(extra or {}) do event[key] = value end
  return event
end

local function fetch(client, options, done)
  options.id = options.id or "2026-11-28"
  options.role = options.role or "meta"
  options.url = options.url or "https://x/v1/journeys/cloud/en/2026-11-28/meta.json"
  client:download(options, function(ok, info, note, err)
    done{ ok = ok, info = info, note = note, err = err }
  end)
end

return {
  ["a 403 is reported as http, never as a commit"] = function(t)
    local fake, client = install(scriptedNetwork{ ended(403, { bytesTransferred = 9 }) })
    local got
    fetch(client, { bytes = 790 }, function(result) got = result end)

    t.eq(got.ok, false, "a 403 is not a transfer")
    t.eq(got.note, "http")
    t.eq(got.info.status, 403)
    t.eq(got.info.terminal, true, "a 403 must not be retried")
    t.contains(got.err, "403")
    t.eq(fake.has("journeys/2026-11-28/meta.json"), false, "nothing may be committed")
  end,

  ["a 429 is retryable, so it keeps the network note"] = function(t)
    local _, client = install(scriptedNetwork{ ended(429) })
    local got
    fetch(client, { bytes = 790 }, function(result) got = result end)
    t.eq(got.ok, false)
    t.eq(got.note, "network")
    t.eq(got.info.terminal, false)
  end,

  ["a 500 stays retryable too"] = function(t)
    local _, client = install(scriptedNetwork{ ended(500) })
    local got
    fetch(client, { bytes = 790 }, function(result) got = result end)
    t.eq(got.note, "network")
    t.eq(got.info.terminal, false)
  end,

  ["a short body that reports its total is a failed transfer"] = function(t)
    local _, client = install(scriptedNetwork{ ended(200, { total = 12, bytesTransferred = 12 }) })
    local got
    fetch(client, { bytes = 790 }, function(result) got = result end)
    t.eq(got.ok, false)
    t.eq(got.note, "network")
    t.contains(got.err, "incomplete")
  end,

  ["a 200 writes the file and the commit is one rename"] = function(t)
    local fake
    local network = scriptedNetwork({ ended(200, { total = 4, bytesTransferred = 4 }) },
      function(filename) fake.put(filename, "meta") end)
    local client
    fake, client = install(network)

    local got
    fetch(client, { bytes = 4 }, function(result) got = result end)

    t.eq(got.ok, true, "a complete transfer commits")
    t.eq(got.note, nil, "commit success carries no note")
    t.eq(fake.file("journeys/2026-11-28/meta.json"), "meta")
    t.eq(fake.has("journeys/2026-11-28/meta.json.part"), false, "the part is consumed by the commit")
  end,

  ["the token rides in the query string, not a header"] = function(t)
    local network = scriptedNetwork{ ended(403) }
    local _, client = install(network)
    fetch(client, { bytes = 4, token = "abc" }, function() end)
    t.eq(network.calls[1].url,
      "https://x/v1/journeys/cloud/en/2026-11-28/meta.json?t=abc")
    t.eq(network.calls[1].baseDirectory, "APPSUPPORT")
    t.eq(network.calls[1].filename, "journeys/2026-11-28/meta.json.part")
  end,
}
