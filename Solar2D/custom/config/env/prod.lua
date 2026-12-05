-- Journey Store — PRODUCTION target.
--
-- NO SECRETS (N-13). Selected by `env.target = "prod"` (default for env.mode == "production").
--
-- Cloudflare: bucket journey-media, Worker journey-api (the default env), Polar live
-- (api.polar.sh). Nothing here may be flipped for a test — a staging test belongs in stage.lua.
--
-- The API base is a workers.dev subdomain, not journeys.kwiksher.com: kwiksher.com is not a
-- Cloudflare zone, so a Worker custom domain is not available (AD-16 / OQ-9). That makes the host
-- part of the shipped binary with no DNS to re-point, so changing it later costs an app release;
-- moving kwiksher.com (or just a `journeys` subdomain zone) to Cloudflare is the upgrade path.
return {
  name = "prod",

  apiBase = "https://journey-api.kwiksher.workers.dev/v1",
  allowInsecureHttp = false,
  mediaToken = true,

  polarSandbox = false,          -- api.polar.sh
  polarOrgId = "00000000-0000-0000-0000-000000000000",

  -- Never true in a shipped build: `iap_badger` in debug mode grants the archive to anyone who
  -- presses UNLOCK, and the player is told so by an alert. A beta device build belongs on `stage`,
  -- where the same switch is on (R-40). Flip this only for a beta build you are handing to a tester
  -- and will not submit.
  storeDebug = false,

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
