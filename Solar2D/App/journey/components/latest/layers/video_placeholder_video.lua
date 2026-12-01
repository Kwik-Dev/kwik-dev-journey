local parent,root, M = newModule(...)
local layerProps = require(M.layerMod).layerProps or {}

local M = {
  properties = {
    
    target = "video_placeholder",
    loop     = "true",
    rewind   = "true",
    isLocal  = "true",
    url      = "videos/journey-cloud-sandbox.mp4",
    autoPlay = "true",
    
  },
  actions = {
    
    onCompelete = ""
    
  },
  layerProps = layerProps
}
--
M.singleNames = {"PagePrevM", "PageNextM"}
--
M.x = layerProps.x
M.y = layerProps.y
--
return require("components.kwik.layer_video").set(M)
