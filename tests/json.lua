-- tests/json.lua — a small JSON codec for the headless suite.
--
-- The app uses Solar2D's plugin `json` (encode/decode). The vendored `pretty.json` in
-- lua_modules is not loadable outside Solar2D (`parser.lua: attempt to call a nil value (field
-- 'new')`), so the suite carries its own: objects, arrays, strings, numbers, booleans, null, with
-- the escapes JSON actually allows. It is deliberately strict — a decoder that shrugs at bad input
-- would hide exactly the corruption `index_json` is supposed to quarantine.

local M = {}

M.null = setmetatable({}, { __tostring = function() return "null" end })

-- ------------------------------------------------------------------ encode

local ESCAPES = {
  ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
  ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function encode_string(value)
  return '"' .. value:gsub('[%c"\\]', function(char)
    return ESCAPES[char] or string.format("\\u%04x", char:byte())
  end) .. '"'
end

local function is_array(value)
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" then return false end
    count = count + 1
  end
  if count == 0 then return true end
  for index = 1, count do
    if value[index] == nil then return false end
  end
  return true
end

local encode_value

function encode_value(value)
  local kind = type(value)
  if value == nil or value == M.null then return "null" end
  if kind == "boolean" then return tostring(value) end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return "null" end
    if value == math.floor(value) then return string.format("%d", value) end
    return string.format("%.14g", value)
  end
  if kind == "string" then return encode_string(value) end
  if kind ~= "table" then
    error("cannot encode a " .. kind)
  end
  local pieces = {}
  if is_array(value) then
    for index = 1, #value do
      pieces[#pieces + 1] = encode_value(value[index])
    end
    return "[" .. table.concat(pieces, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = tostring(key) end
  table.sort(keys)
  for _, key in ipairs(keys) do
    pieces[#pieces + 1] = encode_string(key) .. ":" .. encode_value(value[key])
  end
  return "{" .. table.concat(pieces, ",") .. "}"
end

function M.encode(value)
  return encode_value(value)
end

-- ------------------------------------------------------------------ decode

local function skip(text, position)
  local _, stop = text:find("^[ \t\r\n]*", position)
  return stop + 1
end

local function decode_value(text, position)

  local function fail(message)
    error(string.format("%s at %d", message, position), 0)
  end

  position = skip(text, position)
  local char = text:sub(position, position)

  if char == "{" then
    local object = {}
    position = skip(text, position + 1)
    if text:sub(position, position) == "}" then return object, position + 1 end
    while true do
      position = skip(text, position)
      if text:sub(position, position) ~= '"' then fail("expected a key") end
      local key
      key, position = decode_value(text, position)
      position = skip(text, position)
      if text:sub(position, position) ~= ":" then fail("expected ':'") end
      local value
      value, position = decode_value(text, position + 1)
      object[key] = value
      position = skip(text, position)
      local separator = text:sub(position, position)
      if separator == "}" then return object, position + 1 end
      if separator ~= "," then fail("expected ',' or '}'") end
      position = position + 1
    end
  end

  if char == "[" then
    local array = {}
    position = skip(text, position + 1)
    if text:sub(position, position) == "]" then return array, position + 1 end
    while true do
      local value
      value, position = decode_value(text, position)
      array[#array + 1] = value
      position = skip(text, position)
      local separator = text:sub(position, position)
      if separator == "]" then return array, position + 1 end
      if separator ~= "," then fail("expected ',' or ']'") end
      position = position + 1
      position = skip(text, position)
    end
  end

  if char == '"' then
    local pieces = {}
    local index = position + 1
    while true do
      local current = text:sub(index, index)
      if current == "" then fail("unterminated string") end
      if current == '"' then return table.concat(pieces), index + 1 end
      if current == "\\" then
        local escape = text:sub(index + 1, index + 1)
        if escape == "u" then
          local code = tonumber(text:sub(index + 2, index + 5), 16)
          if not code then fail("bad \\u escape") end
          pieces[#pieces + 1] = (code < 128) and string.char(code) or "?"
          index = index + 6
        else
          local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
                        ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
          local replacement = map[escape]
          if not replacement then fail("bad escape \\" .. escape) end
          pieces[#pieces + 1] = replacement
          index = index + 2
        end
      else
        pieces[#pieces + 1] = current
        index = index + 1
      end
    end
  end

  if text:sub(position, position + 3) == "true" then return true, position + 4 end
  if text:sub(position, position + 4) == "false" then return false, position + 5 end
  if text:sub(position, position + 3) == "null" then return M.null, position + 4 end

  local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", position)
  if number and #number > 0 then
    return tonumber(number), position + #number
  end

  fail("unexpected input")
end

function M.decode(text)
  if type(text) ~= "string" then error("json.decode expects a string", 2) end
  local value, position = decode_value(text, 1)
  position = skip(text, position)
  if position <= #text then
    error(string.format("trailing input at %d", position), 2)
  end
  return value
end

return M
