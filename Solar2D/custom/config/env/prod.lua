-- Journey Store — PRODUCTION target.
--
-- NO SECRETS (N-13). Selected by `env.target = "prod"` (default for env.mode == "production").
--
-- Cloudflare: bucket journey-media, Worker journey-api ([env.production] or the default env),
-- Polar live (api.polar.sh). Nothing here may be flipped for a test — a staging test belongs
-- in stage.lua.
return {
  name = "prod",

  apiBase = "https://journeys.kwiksher.com/v1",
  allowInsecureHttp = false,
  mediaToken = true,

  polarSandbox = false,          -- api.polar.sh
  polarOrgId = "00000000-0000-0000-0000-000000000000",

  products = {
    apple  = "com.kwiksher.kwik5.journey.archive",
    google = "com.kwiksher.kwik5.journey.archive",
    polar  = "polar_product_journey_archive",
  },

  mockEntitled = false,          -- never true in a shipped build
  verifyAll = false,
  logLevel = "warn",             -- keep the device log quiet; support reads index.json
  seedFixtureDir = nil,
}
