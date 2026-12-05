-- custom/journey/bt.lua — the procedure: a small behaviour tree runtime (design §10.9).
--
-- The ledger (`fsm.lua`) says what an entry *is*; this says what to *do* next, and where to resume.
-- ~150 lines we own, rather than the generated SMC machinery the bookstore carries, because a
-- download is a policy over three roles and a retry budget — not a page.
--
-- A tick is an event, never `enterFrame` (N-3): a network callback, a retry timer, a resume. A
-- node remembers its position, so returning RUNNING and re-ticking resumes instead of restarting.

local M = {}

M.SUCCESS, M.FAILED, M.RUNNING = "success", "failed", "running"

local function node(kind, fields)
  fields = fields or {}
  fields.kind = kind
  return fields
end

-- ------------------------------------------------------------------ leaves

function M.condition(fn, name)
  return node("condition", { run = fn, name = name })
end

function M.action(fn, name)
  return node("action", { run = fn, name = name })
end

-- ------------------------------------------------------------------ composites

function M.sequence(children)
  return node("sequence", { children = children, index = 1 })
end

function M.fallback(children)
  return node("fallback", { children = children, index = 1 })
end

--- Succeeds if the child does; waits `delays[attempt]` ms between attempts (blackboard `sleep`).
function M.retry(options)
  return node("retry", {
    child = options.child,
    times = options.times or 3,
    delays = options.delays or { 2000, 6000, 15000 },
    attempt = 1,
  })
end

--- Runs the child; a failing child does not fail the parent (a thumb is not a journey, R-60).
function M.best_effort(child)
  return node("best_effort", { child = child })
end

--- The loop a tree cannot express natively: one child run per role, skipping roles with no file.
function M.for_each_role(options)
  return node("for_each_role", {
    roles = options.roles,
    child = options.child,
    index = 1,
    skip = options.skip,
  })
end

-- ------------------------------------------------------------------ tick

local tick

local function reset(node_)
  if node_.index then node_.index = 1 end
  if node_.attempt then node_.attempt = 1 end
  node_.result = nil
  if node_.children then
    for _, child in ipairs(node_.children) do reset(child) end
  end
  if node_.child then reset(node_.child) end
end

tick = function(node_, bb)
  local kind = node_.kind

  if kind == "condition" then
    local ok, result = pcall(node_.run, bb)
    if not ok then
      if bb.log then bb.log("bt condition %s errored: %s", tostring(node_.name), tostring(result)) end
      return M.FAILED
    end
    return result and M.SUCCESS or M.FAILED
  end

  if kind == "action" then
    -- An action may return RUNNING and finish later (a network transfer). Its outcome is stored on
    -- the node, and the next tick consumes it instead of running the action again — which is what
    -- makes a re-tick a *resume* rather than a restart.
    if node_.result ~= nil then
      local finished = node_.result
      node_.result = nil
      return finished
    end
    -- Claim the pending slot BEFORE running: an action whose transfer completes synchronously (a
    -- cached thumb answers immediately) resolves the node inside its own call, and with the slot
    -- set afterwards that result was lost and the action re-ran forever.
    bb.__pending = node_
    bb.__inTick = true
    local ok, result = pcall(node_.run, bb)
    bb.__inTick = false
    if not ok then
      if bb.log then bb.log("bt action %s errored: %s", tostring(node_.name), tostring(result)) end
      if bb.fail then bb.fail(node_.name, tostring(result)) end
      return M.FAILED
    end
    if result == M.RUNNING then
      return M.RUNNING
    end
    if bb.__pending == node_ then bb.__pending = nil end
    if result == M.SUCCESS or result == M.FAILED then return result end
    return result and M.SUCCESS or M.FAILED
  end

  if kind == "sequence" then
    while node_.index <= #node_.children do
      local status = tick(node_.children[node_.index], bb)
      if status == M.RUNNING then return M.RUNNING end
      if status == M.FAILED then
        reset(node_)
        return M.FAILED
      end
      node_.index = node_.index + 1
    end
    reset(node_)
    return M.SUCCESS
  end

  if kind == "fallback" then
    while node_.index <= #node_.children do
      local status = tick(node_.children[node_.index], bb)
      if status == M.RUNNING then return M.RUNNING end
      if status == M.SUCCESS then
        reset(node_)
        return M.SUCCESS
      end
      node_.index = node_.index + 1
    end
    reset(node_)
    return M.FAILED
  end

  if kind == "retry" then
    while node_.attempt <= node_.times do
      local status = tick(node_.child, bb)
      if status ~= M.FAILED then return status end
      -- the server answered "no" (a 403/404): waiting does not change it, so the budget is spent
      -- rather than slept through (`bb.terminal`, KNOWN-ISSUES §32)
      if bb.terminal then break end
      if node_.attempt == node_.times then break end
      local delay = node_.delays[node_.attempt] or node_.delays[#node_.delays]
      node_.attempt = node_.attempt + 1
      reset(node_.child)
      if bb.sleep then
        bb.sleep(delay, node_.attempt)
        return M.RUNNING     -- the retry timer is the next tick
      end
    end
    reset(node_)
    return M.FAILED
  end

  if kind == "best_effort" then
    local status = tick(node_.child, bb)
    if status == M.RUNNING then return M.RUNNING end
    reset(node_)
    return M.SUCCESS
  end

  if kind == "for_each_role" then
    while node_.index <= #node_.roles do
      local role = node_.roles[node_.index]
      if node_.skip and node_.skip(bb, role) then
        node_.index = node_.index + 1
      else
        bb.role = role
        local status = tick(node_.child, bb)
        if status == M.RUNNING then return M.RUNNING end
        if status == M.FAILED then
          reset(node_)
          return M.FAILED
        end
        node_.index = node_.index + 1
      end
    end
    bb.role = nil
    reset(node_)
    return M.SUCCESS
  end

  error("bt: unknown node kind " .. tostring(kind))
end

M.tick = tick
M.reset = reset

--- Hand an outcome to the action that returned RUNNING, so the next tick resumes at its result.
function M.pending(bb, status)
  local node_ = bb and bb.__pending
  if not node_ then return false end
  node_.result = status
  bb.__pending = nil
  -- Resolved synchronously (a cached thumb answers inside its own call)? Then nobody is going to
  -- send another event, so ask for one more tick explicitly.
  if bb.__inTick then bb.__again = true end
  return true
end

--- Run to a decision: ticks repeatedly while the tree keeps returning SUCCESS chains, but a RUNNING
--- result means "wait for an event", so the loop stops there.
function M.run(root, bb, limit)
  local budget = limit or 64
  for _ = 1, budget do
    local status = tick(root, bb)
    if status ~= nil and status ~= M.SUCCESS then return status end
    if status == M.SUCCESS then return status end
  end
  return M.RUNNING
end

return M
