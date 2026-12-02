-- custom/journey/flow/download.lua — the download procedure as data (design §10.9).
--
-- Nothing here talks to the network: every leaf is a function the downloader puts on the
-- blackboard. That is what makes the policy readable, and what lets `tests/bt_spec.lua` run the
-- whole tree against fakes.

local bt = require("custom.journey.bt")

local M = {}

--: `thumb` is not here: it is best-effort and must never fail a journey (R-60).
M.roles = { "meta", "html", "mp4" }

function M.build(bb)
  return bt.fallback{
    -- already done: nothing to do, and re-downloading a complete entry would be a downgrade
    bt.sequence{
      bt.condition(function(b) return b.is_complete() end, "entry_complete"),
      bt.action(function(b) return b.done(true, "already_complete") end, "done"),
    },

    bt.retry{ times = bb.retryTimes or 3, delays = bb.retryDelays or { 2000, 6000, 15000 }, child =
      bt.sequence{
        bt.condition(function(b) return b.entitled_or_free() end, "entitled_or_free"),
        bt.condition(function(b) return b.network_reachable() end, "network_reachable"),
        bt.for_each_role{
          roles = M.roles,
          skip = function(b, role) return b.role_missing(role) end,
          child = bt.sequence{
            bt.action(function(b) return b.fetch_from_offset() end, "fetch_from_offset"),
            bt.condition(function(b) return b.bytes_match() end, "bytes_match"),
            bt.condition(function(b) return b.sha256_ok_when_small() end, "sha256_ok_when_small"),
            bt.action(function(b) return b.commit_and_record() end, "commit_and_record"),
          },
        },
        bt.best_effort(bt.action(function(b) return b.fetch_thumb() end, "fetch_thumb")),
        bt.action(function(b) return b.mark_complete() end, "mark_complete"),
      }},
  }
end

return M
