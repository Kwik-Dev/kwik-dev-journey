-- Journey Store — STAGE target.
--
-- NO SECRETS (N-13). Selected by `env.target = "stage"`.
--
-- Stage is a full Cloudflare deployment with its OWN R2 bucket and its OWN Worker env,
-- so a bad publish never touches production content:
--   r2 bucket  journey-media-stage
--   worker     journey-api-stage  ([env.stage] in Server/journey-api/wrangler.toml)
--   polar      sandbox (sandbox-api.polar.sh)
--
-- The host is a workers.dev subdomain, not journeys.stage.kwiksher.com: kwiksher.com is not a
-- Cloudflare zone, so no Worker custom domain exists (AD-16 / OQ-9). `wrangler deploy --env stage`
-- prints the host it deployed to.
return {
  name = "stage",

  apiBase = "https://journey-api-stage.kwiksher.workers.dev/v1",
  allowInsecureHttp = false,

  -- Media is token-gated here exactly as it is in production. The Worker fails closed
  -- (R-50); this flag only decides whether the client attaches the token.
  mediaToken = true,

  polarSandbox = true,           -- sandbox products, real webhook plumbing
  polarOrgId = "00000000-0000-0000-0000-000000000000",

  products = {
    apple  = "com.kwiksher.kwik5.journey.archive",
    google = "com.kwiksher.kwik5.journey.archive",
    polar  = "polar_product_journey_archive",
  },

  mockEntitled = false,
  verifyAll = false,             -- the device rule: size mandatory, sha256 only ≤ 32 MB
  logLevel = "info",
  seedFixtureDir = nil,
}
