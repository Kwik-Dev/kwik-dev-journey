-- tests/bt_spec.lua — the tree runtime and the download flow against fakes.

local bt = require("custom.journey.bt")
local flow = require("custom.journey.flow.download")

--- A blackboard whose network is a script: each `fetch_from_offset` call pops the next outcome.
local function blackboard(script, options)
  options = options or {}
  local bb
  bb = {
    log = function() end,
    role = nil,
    roles_done = {},
    events = {},
    calls = { fetch = 0, commit = 0, sleep = 0 },
    retryTimes = options.retryTimes or 3,
    retryDelays = { 2, 6, 15 },
    sleep = function(delay, attempt)
      bb.calls.sleep = bb.calls.sleep + 1
      bb.events[#bb.events + 1] = "sleep" .. tostring(attempt)
      bb.pendingRetry = true
    end,
  }
  local index = 0
  bb.is_complete = function() return options.complete == true end
  bb.entitled_or_free = function() return options.entitled ~= false end
  bb.network_reachable = function() return options.reachable ~= false end
  bb.role_missing = function(role) return options.missing and options.missing[role] == true end
  bb.done = function(ok, note)
    bb.events[#bb.events + 1] = "done:" .. tostring(note)
    bb.finished = true
    return true
  end
  bb.fetch_from_offset = function()
    bb.calls.fetch = bb.calls.fetch + 1
    index = index + 1
    local outcome = script[index]
    bb.events[#bb.events + 1] = "fetch:" .. tostring(outcome or "ok")
    if outcome == false then
      bb.networkDown = true
      return bt.FAILED
    end
    return bt.SUCCESS
  end
  bb.bytes_match = function() return options.bytesOk ~= false end
  bb.sha256_ok_when_small = function() return options.shaOk ~= false end
  bb.commit_and_record = function()
    bb.calls.commit = bb.calls.commit + 1
    bb.roles_done[#bb.roles_done + 1] = bb.role
    return true
  end
  bb.fetch_thumb = function() return options.thumbFails and bt.FAILED or bt.SUCCESS end
  bb.mark_complete = function()
    bb.events[#bb.events + 1] = "complete"
    bb.completed = true
    return true
  end
  return bb
end

return {
  ["sequence stops at the first failure and resets"] = function(t)
    local calls = {}
    local tree = bt.sequence{
      bt.action(function() calls[#calls + 1] = "a" return true end),
      bt.action(function() calls[#calls + 1] = "b" return false end),
      bt.action(function() calls[#calls + 1] = "c" return true end),
    }
    t.eq(bt.tick(tree, { log = function() end }), bt.FAILED)
    t.deep_eq(calls, { "a", "b" })
    t.eq(tree.index, 1, "the sequence rewinds")
  end,

  ["fallback takes the first success"] = function(t)
    local tree = bt.fallback{
      bt.action(function() return false end),
      bt.action(function() return true end),
    }
    t.eq(bt.tick(tree, { log = function() end }), bt.SUCCESS)
    t.eq(tree.index, 1)
  end,

  ["a condition failing is not an error, it is FAILED"] = function(t)
    local tree = bt.condition(function() error("boom") end)
    t.eq(bt.tick(tree, { log = function() end }), bt.FAILED)
  end,

  ["retry waits between attempts and gives up"] = function(t)
    local bb = blackboard({ false, false, false }, { retryTimes = 3 })
    local tree = bt.retry{ times = 3, delays = { 2, 6, 15 }, child = bt.action(bb.fetch_from_offset) }
    t.eq(bt.tick(tree, bb), bt.RUNNING, "first attempt fails, a retry timer takes over")
    t.eq(bb.calls.fetch, 1)
    t.eq(bt.tick(tree, bb), bt.RUNNING)
    t.eq(bt.tick(tree, bb), bt.FAILED, "three attempts exhausted")
    t.eq(bb.calls.sleep, 2)
  end,

  ["best_effort swallows a failure"] = function(t)
    local tree = bt.sequence{
      bt.best_effort(bt.action(function() return false end)),
      bt.action(function() return true end),
    }
    t.eq(bt.tick(tree, { log = function() end }), bt.SUCCESS)
  end,

  ["for_each_role visits each role with a file and skips the rest"] = function(t)
    local seen = {}
    local tree = bt.for_each_role{
      roles = { "meta", "html", "mp4" },
      skip = function(_, role) return role == "html" end,
      child = bt.action(function(bb) seen[#seen + 1] = bb.role return true end),
    }
    t.eq(bt.tick(tree, { log = function() end }), bt.SUCCESS)
    t.deep_eq(seen, { "meta", "mp4" })
  end,

  ["the download flow commits meta, html and mp4 in order"] = function(t)
    local bb = blackboard({ true, true, true })
    local tree = flow.build(bb)
    t.eq(bt.tick(tree, bb), bt.SUCCESS)
    t.deep_eq(bb.roles_done, { "meta", "html", "mp4" })
    t.eq(bb.completed, true)
    t.eq(bb.calls.commit, 3)
  end,

  ["a complete entry short-circuits before touching the network"] = function(t)
    local bb = blackboard({ true }, { complete = true })
    t.eq(bt.tick(flow.build(bb), bb), bt.SUCCESS)
    t.eq(bb.calls.fetch, 0)
    t.eq(bb.events[1], "done:already_complete")
  end,

  ["the flow refuses an unentitled journey without a download attempt"] = function(t)
    -- entitled_or_free sits inside RETRY (design §10.9), so a refusal looks like a failed attempt
    -- and burns the budget before the flow gives up. What matters is that nothing was fetched.
    local bb = blackboard({ true, true, true }, { entitled = false })
    local tree = flow.build(bb)
    t.eq(bt.tick(tree, bb), bt.RUNNING)
    t.eq(bt.tick(tree, bb), bt.RUNNING)
    t.eq(bt.tick(tree, bb), bt.FAILED)
    t.eq(bb.calls.fetch, 0)
    t.eq(bb.completed, nil)
  end,

  ["a network failure inside the flow is retried, then gives up"] = function(t)
    local bb = blackboard({ false, false, false }, { retryTimes = 3 })
    local tree = flow.build(bb)
    t.eq(bt.tick(tree, bb), bt.RUNNING)
    t.eq(bt.tick(tree, bb), bt.RUNNING)
    t.eq(bt.tick(tree, bb), bt.FAILED)
    t.eq(bb.calls.sleep, 2)
  end,

  ["a failing thumb does not fail the journey"] = function(t)
    local bb = blackboard({ true, true, true }, { thumbFails = true })
    t.eq(bt.tick(flow.build(bb), bb), bt.SUCCESS)
    t.eq(bb.completed, true)
  end,

  ["a missing mp4 role is skipped, not failed"] = function(t)
    local bb = blackboard({ true, true }, { missing = { mp4 = true } })
    t.eq(bt.tick(flow.build(bb), bb), bt.SUCCESS)
    t.deep_eq(bb.roles_done, { "meta", "html" })
  end,

  ["a byte mismatch fails the flow"] = function(t)
    local bb = blackboard({ true, true, true }, { bytesOk = false, retryTimes = 1 })
    t.eq(bt.tick(flow.build(bb), bb), bt.FAILED)
    t.eq(bb.completed, nil)
  end,
}
