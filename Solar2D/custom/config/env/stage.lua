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

  -- STAGE-ONLY stopgap until T-7.6 mints tokens from a receipt. One static token per journey id —
  -- the id as it appears in the bucket path (`journeys/<set>/<lang>/<id>/…`, i.e. `2026-01-01`), not
  -- the namespaced record key (`fixtures__en__2026-01-01`). The Worker compares the token's `sub` to
  -- that path segment, so one token unlocks exactly the journey it names. These are PUBLIC — they ship in this file — which is why `config.lua`
  -- refuses `devToken`/`devTokens` on prod. Mint or refresh one with:
  --
  --   Scripts/stage_token.py --id <journey-id> --secret-from .env.stage
  --
  -- Signed with the stage Worker's SIGNING_SECRET, so rotating that secret invalidates every token
  -- here (re-run the command), and an expired token needs a new build of the app.
  devTokens = {
    ["2026-01-01"] = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIyMDI2LTAxLTAxIiwic2NvcGUiOiJtZWRpYSIsImlhdCI6MTc5NjQ0Nzg0NSwiZXhwIjoxODI3OTgzODQ1fQ.WLKu4rztPKWNQIMD339cULARQsj32bJzq79PCV7Z8wg",
    ["2026-12-05"] = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIyMDI2LTEyLTA1Iiwic2NvcGUiOiJtZWRpYSIsImlhdCI6MTc5NjQ0ODM1MiwiZXhwIjoxODI3OTg0MzUyfQ.XvDfP-jWc-_8lJ4TTRaLlXpyvTcba-ZgfMG7zkfq9Ww",
  },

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
