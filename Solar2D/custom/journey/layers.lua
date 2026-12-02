-- custom/journey/layers.lua — which journey the `latest` page is showing, and how it is bound.
--
-- The page's two native layers are fed from the app bundle by default. When a downloaded journey
-- should be shown instead, this module puts the Application Support path on those two layer
-- instances only (design §6.4); `native_dir.install()` is what makes that override survive the
-- class's own create.
--
-- Resolution order (R-20): the catalog's `latest` if it is complete on disk → the newest complete
-- download (so a deleted latest does not look like a downgrade) → the embedded baseline.

local catalog = require("custom.journey.catalog")

local M = {}

--- @param index table|nil
--- @return { kind = "downloaded"|"embedded", id, baseDir, dirPrefix, html, mp4, how }
function M.source(index)
  if not index then
    local ok, journey = pcall(require, "custom.journey")
    index = ok and journey.index() or nil
  end
  if not index then return { kind = "embedded" } end

  local latest = catalog.latestId(index)
  local record = latest and index.downloads[latest]
  local chosen, how

  if record and record.status == "complete" then
    chosen, how = latest, "latest"
  else
    local newest = catalog.newestComplete(index)
    if newest and newest ~= latest then
      chosen, how = newest, "newest_complete"
    end
  end

  if not chosen then return { kind = "embedded" } end

  local entry = catalog.find(index, chosen)
  return {
    kind = "downloaded",
    id = chosen,
    title = entry and entry.title or chosen,
    baseDir = system.ApplicationSupportDirectory,
    dirPrefix = "journeys/" .. chosen .. "/",
    html = "journey.html",
    mp4 = "journey.mp4",
    how = how,
  }
end

--- Bind the latest page's `web` and `video` layers to `src`. Called from the page prelude, so it
--- runs before the scene instantiates the classes.
function M.bind(book, page)
  local journey = require("custom.journey")
  local src = M.source(journey.index())
  if src.kind ~= "downloaded" then
    journey.log("latest source=embedded")
    return src
  end

  local ok, err = pcall(function()
    local web = require("App." .. book .. ".components." .. page .. ".layers.web_placeholder_web")
    web.properties.isLocal, web.properties.url = true, src.html
    web.properties.baseDir, web.properties.dirPrefix = src.baseDir, src.dirPrefix

    local video = require("App." .. book .. ".components." .. page .. ".layers.video_placeholder_video")
    video.properties.isLocal, video.properties.url = true, src.mp4
    video.properties.baseDir, video.properties.dirPrefix = src.baseDir, src.dirPrefix
  end)
  if not ok then
    journey.log("latest bind failed: %s", tostring(err))
    return { kind = "embedded" }
  end

  journey.log("latest source=downloaded id=%s how=%s", tostring(src.id), tostring(src.how))
  return src
end

--- True when the catalog advertises something newer than what the page is bound to (T-4.3).
function M.pendingNewer(index, bound)
  if not index then return false end
  local latest = catalog.latestId(index)
  if not latest then return false end
  if not bound or bound.kind ~= "downloaded" then return true end
  return bound.id ~= latest
end

return M
