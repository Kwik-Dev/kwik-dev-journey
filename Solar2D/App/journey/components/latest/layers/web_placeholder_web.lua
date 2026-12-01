local parent,root, M = newModule(...)
local layerProps = require(M.layerMod).layerProps or {}

local M = {
  properties = {
    
    target   = "web_placeholder",
    isLocal  = "true",
    url      = "journey-cloud-sandbox.html",
    width    = 215,
    height   = 121
    
  },
  layerProps = layerProps
}
--
return require("components.kwik.layer_web").set(M)
