-- tests/fakefs.lua — an in-memory application-support directory.
--
-- `paths` takes its `system`/`io`/`os`/`lfs` through `paths.setDeps`, so the whole filesystem half
-- of the store can be exercised without a Simulator, a sandbox, or a temp dir to clean up after.

local F = {}

local function parentOf(path)
  return path:match("^(.*)/[^/]+$")
end

function F.new()
  local state = { files = {}, dirs = { ["/APPSUPPORT"] = true } }

  local io_ = {
    open = function(path, mode)
      if mode == "r" or mode == "rb" then
        local body = state.files[path]
        if not body then return nil, "no such file" end
        local position = 1
        return {
          read = function(_, format)
            if format == "*a" then
              local rest = body:sub(position)
              position = #body + 1
              return rest
            end
            local char = body:sub(position, position)
            position = position + 1
            return char ~= "" and char or nil
          end,
          seek = function(_, whence)
            if whence == "end" then
              position = #body + 1
              return #body
            end
            return position
          end,
          close = function() return true end,
        }
      elseif mode == "w" or mode == "wb" then
        local dir = parentOf(path)
        if dir and not state.dirs[dir] then return nil, "no such directory: " .. dir end
        state.files[path] = ""
        return {
          write = function(_, ...)
            for index = 1, select("#", ...) do
              state.files[path] = state.files[path] .. tostring((select(index, ...)))
            end
            return true
          end,
          close = function() return true end,
        }
      end
      return nil, "unsupported mode " .. tostring(mode)
    end,
  }

  local lfs_ = {
    attributes = function(path)
      if state.dirs[path] then return { mode = "directory" } end
      if state.files[path] then return { mode = "file", size = #state.files[path] } end
      return nil
    end,
    mkdir = function(path)
      state.dirs[path] = true
      return true
    end,
    dir = function(path)
      if not state.dirs[path] then error("lfs.dir: not a directory: " .. tostring(path)) end
      local names = { ".", ".." }
      local prefix = path .. "/"
      for file in pairs(state.files) do
        if file:sub(1, #prefix) == prefix then
          local rest = file:sub(#prefix + 1)
          if not rest:find("/") then names[#names + 1] = rest end
        end
      end
      for dir in pairs(state.dirs) do
        if dir ~= path and dir:sub(1, #prefix) == prefix then
          local rest = dir:sub(#prefix + 1)
          if not rest:find("/") then names[#names + 1] = rest end
        end
      end
      local index = 0
      return function()
        index = index + 1
        return names[index]
      end
    end,
  }

  local os_ = {
    remove = function(path)
      if state.files[path] then state.files[path] = nil return true end
      if state.dirs[path] and path ~= "/APPSUPPORT" then state.dirs[path] = nil return true end
      return nil, "ENOENT", 2
    end,
    rename = function(from, to)
      local dir = parentOf(to)
      if dir and not state.dirs[dir] then return nil, "ENOENT", 2 end
      if state.files[from] then
        state.files[to] = state.files[from]
        state.files[from] = nil
        return true
      end
      -- a directory rename moves everything under it (the real os.rename does this)
      if state.dirs[from] then
        local files = {}
        for key, value in pairs(state.files) do
          if key == from or key:sub(1, #from + 1) == from .. "/" then
            files[key] = value
          end
        end
        for key, value in pairs(files) do
          state.files[key] = nil
          state.files[to .. key:sub(#from + 1)] = value
        end
        local dirs = {}
        for key in pairs(state.dirs) do
          if key == from or key:sub(1, #from + 1) == from .. "/" then dirs[key] = true end
        end
        for key in pairs(dirs) do
          state.dirs[key] = nil
          state.dirs[to .. key:sub(#from + 1)] = true
        end
        return true
      end
      return nil, "ENOENT", 2
    end,
    date = os.date,
    time = os.time,
  }

  local system_ = {
    ApplicationSupportDirectory = "APPSUPPORT",
    pathForFile = function(rel, root)
      if root ~= "APPSUPPORT" then return nil end
      return "/APPSUPPORT/" .. rel
    end,
  }

  local fake = {
    state = state,
    io = io_,
    lfs = lfs_,
    os = os_,
    system = system_,
    deps = { system = system_, io = io_, os = os_, lfs = lfs_ },
  }

  function fake.file(rel)
    return state.files["/APPSUPPORT/" .. rel]
  end

  function fake.put(rel, body)
    local path = "/APPSUPPORT/" .. rel
    local dir = parentOf(path)
    while dir and not state.dirs[dir] do
      state.dirs[dir] = true
      dir = parentOf(dir)
    end
    state.files[path] = body
  end

  function fake.has(rel)
    return state.files["/APPSUPPORT/" .. rel] ~= nil
  end

  function fake.names()
    local out = {}
    for path in pairs(state.files) do out[#out + 1] = path end
    table.sort(out)
    return out
  end

  return fake
end

return F
