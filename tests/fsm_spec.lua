-- tests/fsm_spec.lua — the ledger, checked against the diagram (design §10.8).

local fsm = require("custom.journey.fsm")

local DIAGRAM = "docs/JOURNEY-STORE-DIAGRAMS.md"

--- Every `A --> B` edge of the §5 state diagram, as `from -> to` (`*` is the terminal delete).
local function diagram_edges()
  local handle = assert(io.open(DIAGRAM, "r"), "cannot open " .. DIAGRAM)
  local body = handle:read("*a")
  handle:close()

  local start = body:find("## 5%.", 1)
  local stop = body:find("## 6%.", start or 1)
  local section = body:sub(start or 1, (stop or #body) - 1)

  local edges = {}
  for from, to in section:gmatch("([%w_%[%*%]]+)%s*%-%->%s*([%w_%[%*%]]+)") do
    if from ~= "[*]" then
      edges[from .. "->" .. to] = true
    end
  end
  return edges
end

local function code_edges()
  local edges = {}
  for from, row in pairs(fsm.allowed) do
    for _, to in pairs(row) do
      local target = (to == false) and "[*]" or to
      edges[from .. "->" .. target] = true
    end
  end
  return edges
end

return {
  ["every legal transition moves to a real state or deletes"] = function(t)
    for from, row in pairs(fsm.allowed) do
      t.ok(fsm.allowed[from], "row " .. from)
      for event, to in pairs(row) do
        if to ~= false then
          local known = false
          for _, state in ipairs(fsm.states) do
            if state == to then known = true end
          end
          t.ok(known, from .. " --" .. event .. "--> unknown state " .. tostring(to))
        end
      end
    end
  end,

  ["the code and diagram 5 are the same edge set"] = function(t)
    local code = code_edges()
    local diagram = diagram_edges()
    for edge in pairs(code) do
      if not diagram[edge] then
        t.ok(false, "code has " .. edge .. " but the diagram does not")
      end
    end
    for edge in pairs(diagram) do
      if not code[edge] then
        t.ok(false, "the diagram has " .. edge .. " but the code does not")
      end
    end
  end,

  ["an illegal event is refused with a reason, never guessed"] = function(t)
    local to, reason = fsm.next("complete", "download")
    t.is_nil(to)
    t.contains(reason, "illegal download from complete")
    t.is_nil(fsm.next("nonsense", "download"))
  end,

  ["delete is a legal transition that ends the entry"] = function(t)
    t.eq(fsm.next("complete", "delete"), false)
    t.eq(fsm.next("stale", "delete"), false)
    t.eq(fsm.next("failed", "delete"), false)
  end,

  ["transient states are demoted on boot"] = function(t)
    t.eq(fsm.isTransient("downloading"), true)
    t.eq(fsm.isTransient("verifying"), true)
    t.eq(fsm.isTransient("pending"), false)

    local record = { id = "2026-01-01", status = "downloading" }
    t.eq(fsm.bootDemote(record), true)
    t.eq(record.status, "pending")
    t.eq(record.lastError, "interrupted")
    t.eq(fsm.bootDemote(record), false)
  end,

  ["apply writes the state and keeps a reason on failure"] = function(t)
    local lines = {}
    local record = { id = "2026-01-01", status = "downloading" }
    local to = fsm.apply(record, "fail", "network", function(line) lines[#lines + 1] = line end)
    t.eq(to, "failed")
    t.eq(record.lastError, "network")
    t.contains(lines[1], "downloading --fail--> failed")

    local record2 = { id = "2026-01-01", status = "verifying", lastError = "old" }
    fsm.apply(record2, "ok")
    t.eq(record2.status, "complete")
    t.is_nil(record2.lastError, "success clears the error")
  end,

  ["an illegal apply leaves the record alone"] = function(t)
    local record = { id = "2026-01-01", status = "complete" }
    local to = fsm.apply(record, "download")
    t.is_nil(to)
    t.eq(record.status, "complete")
  end,
}
