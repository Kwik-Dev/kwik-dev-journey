-- Journey Store — LOCAL DEVELOPMENT target.
--
-- NO SECRETS (N-13). This file ships inside the app; anything in here is public.
-- Selected by `env.target = "dev"` (default for env.mode == "development").
--
-- Pairs with: a local static file server, e.g.
--   python3 -m http.server -d out 8088      → http://127.0.0.1:8088/v1
-- See docs/JOURNEY-STORE-ENVIRONMENTS.md for the whole matrix.
return {
  name = "dev",

  -- Local server: the layout is identical to the Worker's paths, which is why the
  -- same catalog/media code runs unchanged against a plain directory.
  apiBase = "http://127.0.0.1:8088/v1",
  allowInsecureHttp = true,      -- http:// is refused in stage/prod

  -- A static server cannot check a token, so the client simply does not send one.
  -- The local Worker alternative keeps tokens on: ALLOW_OPEN_MEDIA=true in .dev.vars.
  mediaToken = false,

  polarSandbox = true,
  polarOrgId = "00000000-0000-0000-0000-000000000000",

  products = {
    apple  = "com.kwiksher.kwik5.journey.archive",
    google = "com.kwiksher.kwik5.journey.archive",
    polar  = "polar_product_journey_archive",
  },

  -- dev affordances
  devProvider = "apple",         -- the Simulator has no store, but iap_badger can fake one
  sourceMode = "layers",         -- §6.2; "page" is the unbuilt alternative
  mockEntitled = false,          -- true = skip the store, pretend the archive is bought
  verifyAll = true,              -- desktop/dev can afford a whole-file sha256
  logLevel = "debug",            -- debug | info | warn
  seedFixtureDir = "journeys/2026-12-01",  -- the staged fixture, for smoke tests
}
