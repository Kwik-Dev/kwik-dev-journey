-- custom/journey/web_access.lua — let a native WebView open a LOCAL page on Android.
--
-- Android 30+ ships `WebView.setAllowFileAccess = false`, so every local page fails to load with
-- `net::ERR_ACCESS_DENIED` on its own `file:///data/user/0/<pkg>/…` URL — the app-private path is not
-- the problem, the setting is. Solar2D exposes the toggle as a native property (forum: "Access Denied
-- on Android for WebView", where `webView:setNativeProperty("setAllowFileAccess", true)` fixed the
-- same symptom on a Samsung phone; the colon matters).
--
-- The flag has to be on BEFORE the load, and a view whose `request()` already ran has to be asked
-- again — hence `open()` rather than a bare `request()`. Both places that own a web view use it:
-- `native_dir.lua` (the Kwik `layer_web` class) and `viewer.lua` (the full-screen report). Desktop
-- builds are skipped: the key does not exist there, which is why the forum user saw a warning in the
-- Simulator.
--
-- Nothing here is needed on iOS or in the Simulator, where the resource directory is a real directory.

local M = {}

local function log(fmt, ...)
  print("[journey] " .. string.format(fmt, ...))
end

--- allow(web) -> true when the Android flag was applied.
function M.allow(web)
  if system.getInfo("platformName") ~= "Android" then return false end
  if type(web) ~= "table" or not web.setNativeProperty then return false end
  return (pcall(function() web:setNativeProperty("setAllowFileAccess", true) end))
end

--- open(web, url, baseDir) -> ok, err. The one call a local page should be loaded with.
function M.open(web, url, baseDir)
  local allowed = M.allow(web)
  local ok, err = pcall(function() web:request(url, baseDir) end)
  if not ok then
    log("web_access: request failed for %s: %s", tostring(url), tostring(err))
  elseif allowed then
    log("web_access: local page allowed url=%s", tostring(url))
  end
  return ok, err
end

return M
