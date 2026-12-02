-- custom/journey/fsm.lua — the entry ledger: what a download *is*, and what is legal next.
--
-- Pure (no io, no display, no network) so the whole table is unit-tested headless, and the diagram
-- in `docs/JOURNEY-STORE-DIAGRAMS.md` §5 is checked against it by `tests/fsm_spec.lua` rather than by
-- discipline (design §10.8).
--
-- `false` as a target means "the entry ends here": the transition is legal and removes the record.

local M = {}

M.states = { "available", "pending", "downloading", "verifying", "retrying",
             "complete", "stale", "failed" }

M.allowed = {
  available   = { download = "downloading", queued = "pending", delete = false },
  pending     = { download = "downloading", drop = "available", delete = false },
  downloading = { received = "verifying", cancel = "pending", suspend = "pending", fail = "failed" },
  verifying   = { ok = "complete", retry = "retrying", fail = "failed" },
  retrying    = { download = "downloading", give_up = "failed" },
  complete    = { stale = "stale", delete = false },
  stale       = { download = "downloading", delete = false },
  failed      = { download = "downloading", drop = "available", delete = false },
}

--- Returns to (a state, or false = delete the entry) and nil, or nil + reason when illegal.
--- Never throws and never guesses: an illegal event is a caller bug, and dropping it must not
--- corrupt the entry.
function M.next(from, event)
  local row = M.allowed[from]
  if not row or row[event] == nil then
    return nil, string.format("illegal %s from %s", tostring(event), tostring(from))
  end
  return row[event]
end

--- `downloading` and `verifying` are never persisted across a process death (invariant 1, US-9).
function M.isTransient(state)
  return state == "downloading" or state == "verifying"
end

function M.bootDemote(record)
  if record and M.isTransient(record.status) then
    record.status = "pending"
    record.lastError = "interrupted"
    return true
  end
  return false
end

--- Apply a transition to one record. Returns the new state (or false), or nil + reason.
function M.apply(record, event, note, log)
  local from = record and record.status or "available"
  local to, reason = M.next(from, event)
  if to == nil then
    if log then log(string.format("fsm illegal id=%s %s --%s", tostring(record and record.id),
      tostring(from), tostring(event))) end
    return nil, reason
  end
  record.status = to
  if to == "failed" then record.lastError = note or record.lastError or "failed" end
  if to == "complete" then record.lastError = nil end
  if log then
    log(string.format("fsm id=%s %s --%s--> %s", tostring(record.id), tostring(from),
      tostring(event), tostring(to)))
  end
  return to
end

return M
