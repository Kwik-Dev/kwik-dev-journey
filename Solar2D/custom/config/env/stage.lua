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
-- The tokens themselves are local state, not source: see stage_tokens.lua (gitignored).
local function stageTokens()
  local ok, tokens = pcall(require, "custom.config.env.stage_tokens")
  if ok and type(tokens) == "table" then return tokens end
  return {}
end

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
  -- STAGE-ONLY stopgap until T-7.6 mints tokens from a receipt. One token per journey id — the id as
  -- it appears in the bucket path (`journeys/<set>/<lang>/<id>/…`), not the namespaced record key
  -- (`cloud__en__2026-11-28`); the Worker compares the token's `sub` to that path segment.
  --
  -- They are NOT in this file: they are per-deployment credentials, so they live in the gitignored
  -- `stage_tokens.lua` beside it and only exist on a machine that minted them. `config.lua` still
  -- refuses a token on prod, and an empty table here means media downloads will 403 until
  -- `Scripts/stage_token.py --id <journey-id> --secret-from .env.stage` has run.
  devTokens = stageTokens(),

  polarSandbox = true,           -- sandbox products, real webhook plumbing
  polarOrgId = "00000000-0000-0000-0000-000000000000",

  -- Faked store purchases, on a device as well as on the Simulator (R-40 as amended): stage is the
  -- beta lane, the iPad testers have no App Store account for this product yet, and the archive is
  -- still a demonstration. `iap_badger` warns with an alert at init, and every purchase logs
  -- "store FAKING PURCHASES on a device". `prod.lua` keeps this false — a shipped build that fakes a
  -- purchase hands the archive to everyone.
  storeDebug = true,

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
