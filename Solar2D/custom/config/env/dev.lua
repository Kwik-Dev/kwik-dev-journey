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

  -- The dev server can check a token (`Scripts/journey_dev_server.py --require-token`), and R-50
  -- says media fails closed, so the dev lane sends one. It is a JWT minted by Scripts/dev_token.py
  -- with a known non-secret: it proves the *server refuses without a token*, not that a dev tree is
  -- protected. Expires 2027-12; re-mint with `Scripts/dev_token.py --id <id>` when it does.
  mediaToken = true,
  devToken = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIyMDI2LTAxLTAxIiwic2NvcGUiOiJtZWRpYSIsImlhdCI6MTc5NjE5MDE5MywiZXhwIjoxODI3NzI2MTkzfQ.GEGd9kwVjG9UyCs-XNgpG-PLKBkZke051Vuwg-5nYXQ",

  polarSandbox = true,
  polarOrgId = "00000000-0000-0000-0000-000000000000",

  products = {
    apple  = "com.kwiksher.kwik5.journey.archive",
    google = "com.kwiksher.kwik5.journey.archive",
    polar  = "polar_product_journey_archive",
  },

  -- dev affordances
  devProvider = "apple",         -- the Simulator has no store, but iap_badger can fake one
  storeDebug = true,             -- faked purchases; the Simulator does this anyway, a dev device needs the key
  sourceMode = "layers",         -- §6.2; "page" is the unbuilt alternative
  mockEntitled = false,          -- true = skip the store, pretend the archive is bought
  verifyAll = true,              -- desktop/dev can afford a whole-file sha256
  logLevel = "debug",            -- debug | info | warn
  seedFixtureDir = "journeys/2026-12-01",  -- the staged fixture, for smoke tests
}
