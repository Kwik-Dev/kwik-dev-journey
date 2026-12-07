-- The Kwik plugin replaces `_G.require` with a wrapper that renames modules into its own namespace
-- (`custom.journey` -> `kwiksher.kwik.custom.journey`, `lib.effect` -> `nanostores.lib.effect`). Every
-- fallback below has to go *around* that wrapper, and this file runs before the plugin loads, so the
-- genuine function is still reachable here.
local rawRequire = require
_G.rawRequire = rawRequire

local M = {}
local lfs = require("lfs")

-- Get the correct resource directory path.
--
-- `pathForFile("")` is nil on Android in a packed build: the resources live inside the APK
-- (`assets/…`) and the scripts in `resource.corona-archive`, so there is no directory to name. It
-- returns a path in the Simulator and on iOS. Concatenating the nil killed the app at boot on the
-- first Android device build — `main.lua:1 -> env.lua:13: attempt to concatenate local 'resourcePath'
-- (a nil value)` — so the two package.path entries below are simply empty there, which is correct:
-- the archive loaders further down resolve every require from the packed name.
local resourcePath = system.pathForFile("", system.ResourceDirectory) or ""
package.path = resourcePath .. "/lua_modules/?.lua;" .. resourcePath .. "/lua_modules/?/?.lua;"..package.path

-- A device build ships no .lua and no loose .lu: every script is compiled into one packed
-- `resource.corona-archive`, with its directory flattened into the file name —
-- `lua_modules/kwiksher/kwik.lua` becomes `lua_modules.kwiksher.kwik.lu` — and the runtime resolves a
-- require name as `<name>.lu` inside that archive. The two package.path entries above describe only the
-- source layout, so on a device `require("kwiksher.kwik")` asks the archive for `kwiksher.kwik.lu` and
-- `lua_modules/kwiksher/kwik.lu`, neither exists, and the app dies with "module 'kwiksher.kwik' not
-- found". In the Simulator the same require resolves through package.path and this loader is never
-- reached.
--
-- `io.open`/`loadfile` cannot help — the archive is one packed file — so the retry has to be a
-- `require` of the prefixed name, and that has to stop the plugin's own loader from rewriting what it
-- gets back. Two rules keep it finite:
--
--   * only names in the plugin's namespace (`kwiksher.…`) get the prefix; project modules
--     (`custom.journey`, `env`, `App.…`) already resolve from the archive under their own name, and
--     prefixing them is what made an earlier attempt grow without bound — the plugin rewrites
--     `custom.journey` into `kwiksher.kwik.custom.journey`, ours prefixed that, the plugin prefixed
--     again: 74 578 iterations of a growing name in ten seconds, and no window ever opened.
--   * never prefix a name that is already prefixed, and give up on absurd lengths.
do
  local loaders = package.loaders or package.searchers
  if loaders then
    local traced = 0   -- the first failures are the ones worth a log line; see below
    loaders[#loaders + 1] = function(name)
      if type(name) ~= "string" or #name > 64 or name:find("^lua_modules%.") then
        return "\n\tno fallback"
      end
      -- Anything that is neither the plugin's namespace nor already a packed path may live under
      -- `lua_modules/` in the archive (`lustache`, `materialui`, …). Names the plugin has rewritten
      -- into its own namespace are refused outright: prefixing those is what fed the growth loop,
      -- because the plugin prefixes whatever comes back.
      if name:find("kwiksher%.", 1, true) then
        return "\n\tno fallback for " .. name
      end
      -- the app's own copy of the library answers for `nanostores.*`: see the vendor loader in
      -- custom/journey.lua. Two copies in one process would be two stores with two states.
      if name == "nanostores" or name:find("^nanostores%.") then
        return "\n\tdeferred to the vendor loader"
      end
      local ok, module = pcall(rawRequire, "lua_modules." .. name)
      -- stderr, not print: print is buffered and the app dies before the buffer flushes, so a support
      -- log lost every diagnostic this loader wrote.
      if traced < 20 then
        traced = traced + 1
        io.stderr:write(string.format("[require] %s -> %s%s\n", name, ok and "ok" or "missing",
          ok and "" or (": " .. tostring(module))))
      end
      if ok and module ~= nil then
        return function() return module end
      end
      return "\n\tno lua_modules." .. name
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
    -- A packed device build has no real `lua_modules/` directory to `chdir` into — Android keeps the
    -- resources inside the APK — and no shell to run an installer with. Returning true is what lets
    -- `main.lua` bootstrap at all; the archive loaders in this file resolve `kwiksher.kwik` from the
    -- packed name instead. iOS device builds have loose files, so they take the path below.
    if system.getInfo("environment") ~= "simulator" then
      print("### packed build: no lua_modules/ directory to chdir into — resolving the plugin from the archive")
      return true
    end
    print("###")
    print("### Please use installer.sh(mac) or installer.bat(win) to set up kwik")
    print("###")
    if mode == "debug" then
      createSymbolicLink()
    else
      -- Check for installer files

      local path
      path = (system.pathForFile("", system.ResourceDirectory) or "") .. "/../"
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