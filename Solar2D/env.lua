local M = {}
local lfs = require("lfs")

-- Get the correct resource directory path
local resourcePath = system.pathForFile("", system.ResourceDirectory)
package.path = resourcePath .. "/lua_modules/?.lua;" .. resourcePath .. "/lua_modules/?/?.lua;"..package.path

-- Device builds do not ship `lua_modules/`: the packager compiles every script and flattens its path
-- into the file name, so `lua_modules/kwiksher/kwik.lua` becomes `lua_modules.kwiksher.kwik.lu`
-- (CompileScriptsInDirectory, then Archive::ResourceLoader looks a require name up as `<name>.lu`).
-- The two package.path entries above only find the *source* layout, and a bundle has no .lua at all,
-- so `require("kwiksher.kwik")` fails there with "module 'kwiksher.kwik' not found" while the same
-- code runs in the Simulator.
--
-- Appended LAST, so it runs only after every normal loader has failed — on the Simulator it never
-- fires. It loads the file itself instead of calling `require` again: the Kwik plugin installs a
-- loader that rewrites `custom.journey` into `kwiksher.kwik.custom.journey`, so a fallback that
-- called require would be rewritten again, and again, for ever (measured: 74 000 iterations in 10 s).
do
  local loaders = package.loaders or package.searchers
  local base = resourcePath
  -- `system.pathForFile` logs a WARNING for every miss, and a failed require probes this loader for
  -- every module it cannot find; `io.open` answers the same question silently.
  local function readable(path)
    local handle = io.open(path, "rb")
    if handle then handle:close() return true end
    return false
  end
  local function try(relative)
    local path = base .. "/" .. relative
    if not readable(path) then return nil end
    local chunk, err = loadfile(path)
    if chunk then return chunk end
    return "\n\t" .. tostring(err)
  end
  if loaders then
    loaders[#loaders + 1] = function(name)
      if name:find("^lua_modules%.") then return "\n\tno further fallback" end
      -- the flattened compiled module: lua_modules/kwiksher/kwik.lua -> lua_modules.kwiksher.kwik.lu
      return try("lua_modules." .. name .. ".lu")
        or try("lua_modules/" .. name .. ".lu")   -- and the unflattened layout, if a packager keeps it
        or ("\n\tno lua_modules." .. name)
    end
  end
end
-- print("Resource path:", resourcePath)
-- print("Package path:", package.path)
-- print("Trying to require kwiksher.kwik...")

--
if os.getenv("LOCAL_LUA_DEBUGGER_VSCODE") == "1" then
  local lldebugger = loadfile(os.getenv("LOCAL_LUA_DEBUGGER_FILEPATH"))()
  lldebugger.start()
end

local archInfo = system.getInfo("architectureInfo")
      local isWindows = archInfo == "x86" or archInfo == "x64" or
                       archInfo == "IA64" or archInfo == "ARM"


local  function createSymbolicLink()
  -- Check if the file exists using absolute path
  local file_path = resourcePath .. "/lua_modules/kwiksher/kwik.lua"
  local file = io.open(file_path, "r")
  if file then
      print("File exists:", file_path)
      file:close()
      return true
  else
    print("File NOT found:", file_path)
    if isWindows then
      print("You may need to run as administrator",
            'runas /user:Administrator "cmd /c mklink /D lua_modules\\kwiksher ..\\..\\kwik5-plugin"')
    else
      local scripts = {
        'mkdir -p '..resourcePath ..'/lua_modules && cd ' .. resourcePath ..'/lua_modules && ln -s ../../../kwik5-plugin kwiksher',
      }
      for i, v in next, scripts do
        print(v)
        os.execute(v)
      end
    end
    --print(system.getInfo("architectureInfo"))
    return false
  end
end

function M.setPlugin(mode)
  local script
  local src = "./lua_modules/kwiksher/kwik/"
  local current_path = system.pathForFile(src, system.ResourceDirectory)
  -- print(current_path)
  if current_path == nil or not lfs.chdir(current_path) then
    print("###")
    print("### Please use installer.sh(mac) or installer.bat(win) to set up kwik")
    print("###")
    if mode == "debug" then
      createSymbolicLink()
    else
      -- Check for installer files

      local path
      path = system.pathForFile("", system.ResourceDirectory).."/../"
      if isWindows then
        path = path:gsub('/', '\\')
      end

      if path then
        print("Found installer file:", path)
        local cmd = 'cd "'.. path.. '"; source update_kwik.sh'
        if isWindows then
           cmd = 'cd "' ..path..'" & start cmd /k call update_kwik.bat'
        end
        -- Let the user decide whether to run setup automatically or manually.
        local function runInstaller(choice)
          if choice == "auto" then
            os.execute(cmd)
          else
            print("Manual setup selected. Run this command in your terminal:")
            print(cmd)
          end
        end

        if native and native.showAlert then
          native.showAlert(
            "Kwik Setup",
            "Installer command is ready. Run automatically now?",
            { "Run Automatically", "Manual" },
            function(event)
              if event.action == "clicked" and event.index == 1 then
                runInstaller("auto")
              else
                runInstaller("manual")
              end
            end
          )
        else
          print("Dialog is unavailable in this environment. Running installer automatically.")
          runInstaller("auto")
        end
      else
        print("No installer found. Please download and run the appropriate installer:")
        print("https://github.com/kwiksher/kwik5-project-template/tree/develop")
      end
    end
    return false
  end

  local current_dir = lfs.currentdir(current_path)
  -- print("current_dir", current_dir)
  --
  local isDir = function(name)
    if type(name) ~= "string" then
      return false
    end
    local is = lfs.chdir(current_dir .. "/" .. name)
    -- print(is)
    if is then
      lfs.chdir(current_dir)
    end
    -- print(is and true or false)
    return is and true or false
  end
  --

  local archInfo = system.getInfo("architectureInfo")
  local isWindows = archInfo == "x86" or archInfo == "x64" or
                   archInfo == "IA64" or archInfo == "ARM"
  --
  if isWindows then
    -- Use the correct path for Windows
    src = '"' .. src:gsub("/", "\\") .. '"'
  else
    src = src:gsub(" ", "\\ ")
  end
  --
  -- print(system.getInfo("environment") )
  if system.getInfo("environment") == "simulator" then
    if mode == "development" then
      if isDir(".template") then
        -- print("development")
        local scripts = {
          'pwd && mv .template template'
        }
        for i, v in next, scripts do
          os.execute(v)
        end
        return false
      end
    elseif mode == "production" then
      if isDir("template") then
        --
        local scripts
        if isWindows then
          scripts = {
            'move template .template',
          }
        else
          scripts = {
            'pwd && mv template .template',
          }
        end
        --
        print(system.getInfo("architectureInfo"))

        for i, v in next, scripts do
          print("Executing: " .. v)
          os.execute(v)
        end
        return false
      end
    end
  end
  return true
end


return M