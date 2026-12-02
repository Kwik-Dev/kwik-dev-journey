-- tests/harness.lua — the smallest thing that can fail loudly.
--
-- A spec is a table of `name = function(t)` where `t` carries the assertions. Nothing is
-- discovered dynamically: every file is listed in tests/run.lua, so a typo is a load error rather
-- than a silently skipped suite.

local H = { passed = 0, failed = 0, failures = {} }

local function fail(message)
  error({ message = message }, 3)
end

local T = {}

function T.eq(actual, expected, label)
  if actual ~= expected then
    fail(string.format("%s: expected %s, got %s", label or "eq", tostring(expected), tostring(actual)))
  end
end

function T.deep_eq(actual, expected, label)
  local function render(value)
    if type(value) ~= "table" then return tostring(value) end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    local pieces = {}
    for _, key in ipairs(keys) do
      pieces[#pieces + 1] = key .. "=" .. render(value[key])
    end
    return "{" .. table.concat(pieces, ",") .. "}"
  end
  local left, right = render(actual), render(expected)
  if left ~= right then
    fail(string.format("%s:\n    expected %s\n    got      %s", label or "deep_eq", right, left))
  end
end

function T.ok(value, label)
  if not value then fail((label or "ok") .. ": expected truthy") end
end

function T.is_nil(value, label)
  if value ~= nil then fail((label or "is_nil") .. ": expected nil, got " .. tostring(value)) end
end

function T.contains(haystack, needle, label)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    fail(string.format("%s: %q does not contain %q", label or "contains", tostring(haystack), tostring(needle)))
  end
end

function T.matches(text, pattern, label)
  if type(text) ~= "string" or not text:match(pattern) then
    fail(string.format("%s: %q does not match %q", label or "matches", tostring(text), pattern))
  end
end

--- `t.raises(function() … end)` passes only when the call errors.
function T.raises(fn, label)
  local ok = pcall(fn)
  if ok then fail((label or "raises") .. ": expected an error, none raised") end
end

function H.run(suite, spec)
  local names = {}
  for name in pairs(spec) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local ok, err = pcall(spec[name], T)
    if ok then
      H.passed = H.passed + 1
      io.write(string.format("  ok   %s › %s\n", suite, name))
    else
      H.failed = H.failed + 1
      local message = type(err) == "table" and err.message or tostring(err)
      H.failures[#H.failures + 1] = string.format("%s › %s\n       %s", suite, name, message)
      io.write(string.format("  FAIL %s › %s\n", suite, name))
    end
  end
end

function H.report()
  io.write(string.format("\n%d passed, %d failed\n", H.passed, H.failed))
  for _, failure in ipairs(H.failures) do
    io.write("  " .. failure .. "\n")
  end
  return H.failed == 0 and 0 or 1
end

return H
