# Journey Store — environments

Three targets, one code path. The app, the Worker and the publisher each pick a target, and a
target means the same thing in all three: **dev talks to a folder, stage and prod talk to
Cloudflare.**

Companion to [`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md) §12 (publishing, credentials) and
§13 (security). Requirement ids: `N-13` (no secrets in the app), `R-44` (configurable API base),
`R-50` (media fails closed).

> **Why Lua files and not `.env`.** The repository blocks `.env*` paths by policy, and Solar2D
> would need a hand-written dotenv parser on top. The same separation therefore ships as typed
> tables — `custom/config/env/{dev,stage,prod}.lua` — read with a plain `require`. They contain
> **no secrets** (`N-13`), so committing them is correct. The genuine dotenv files in this system
> live *outside* the app: `Server/journey-api/.dev.vars` (wrangler) and the publisher's shell
> environment. Both are covered below, and both are gitignored.

---

## 1. The matrix

| | **dev** | **stage** | **prod** |
| --- | --- | --- | --- |
| app target | `env.target = "dev"` (default when `env.mode == "development"`) | `env.target = "stage"` | `env.target = "prod"` (default when `env.mode == "production"`) |
| API base | `http://127.0.0.1:8088/v1` | `https://journey-api-stage.kwiksher.workers.dev/v1` | `https://journey-api.kwiksher.workers.dev/v1` |
| host | loopback | `*.workers.dev` (`OQ-9`: `kwiksher.com` is not a Cloudflare zone, so no custom domain exists) | `*.workers.dev`, same reason; a `journeys` subdomain moved to Cloudflare would restore `AD-16` |
| backend | `Scripts/journey_dev_server.py` — a directory, no Worker (it answers `/v1/catalog`, `If-None-Match` → 304 and `Range` → 206; a plain `http.server` answers none of those) | Worker env `stage` | Worker default env |
| R2 | none | `journey-media-stage` | `journey-media` |
| media token | **off** (`mediaToken = false`) | on | on |
| Polar | sandbox, products optional | sandbox | live `api.polar.sh` |
| store purchases | `iap_badger` debug mode (Simulator fakes it; `storeDebug = true`) | `iap_badger` debug mode on the device too while beta (`storeDebug = true`) — a tester needs no Apple account | live |
| `mockEntitled` | may be `true` locally | false | **false, always** |
| `verifyAll` (whole-file sha256) | true | false | false |
| log level | `debug` | `info` | `warn` |

`mockEntitled` and `mediaToken = false` are the two switches that must never reach a shipped build.
`storeDebug` is the third, and it is the one that changes hands: `stage` sets it so a beta iPad can
open the paywall without an App Store account (`R-40`), `prod` keeps it `false`, and the provider logs
`store FAKING PURCHASES on a device` whenever it is on outside the Simulator. `boot()` logs the
resolved target and the gating switches on one line, so a support log answers "which
environment and is gating on?" without a build number:

```
[journey] boot env=prod api=https://journeys.kwiksher.com/v1 mediaToken=true mockEntitled=false
```

---

## 2. The app side

```lua
-- custom/journey/config.lua
local env = require("env")
local target = env.target                       -- set in Solar2D/main.lua
  or (env.mode == "production" and "prod" or "dev")
local cfg = require("custom.config.env." .. target)

assert(cfg.name == target, "env table/target mismatch")
assert(cfg.allowInsecureHttp or cfg.apiBase:match("^https://"), "plain http refused in " .. target)
assert(target ~= "prod" or not cfg.mockEntitled, "mockEntitled in prod")
```

Selection lives in `main.lua` next to the existing switches, because that is where the build already
decides what it is:

```lua
env.book   = "journey"
env.page   = "latest"
env.mode   = "development"      -- development | production
env.target = "dev"              -- dev | stage | prod   ← only line a build changes
```

Three rules make the file trustworthy:

1. **`env.target` must match the table's `name`.** A copy-pasted `stage.lua` that forgot to rename
   fails at boot instead of quietly shipping stage settings.
2. **Plain `http://` is refused unless `allowInsecureHttp`.** iOS ATS would block it anyway; failing
   in Lua gives a readable line instead of a silent empty catalog.
3. **`prod` refuses `mockEntitled`.** The one flag that would hand the archive away for free.

### Keys

| key | dev | stage | prod | meaning |
| --- | --- | --- | --- | --- |
| `name` | `dev` | `stage` | `prod` | must equal the target |
| `apiBase` | local | stage host | prod host | passed to `remote.lua`, never built by hand (`R-44`) |
| `allowInsecureHttp` | true | false | false | dev only |
| `mediaToken` | false | true | true | attach `?t=` to media; the Worker still fails closed (`R-50`) |
| `polarSandbox` | true | true | false | `sandbox-api.polar.sh` vs `api.polar.sh` |
| `polarOrgId` | placeholder | placeholder | real UUID | public identifier, not a secret |
| `products.apple/google/polar` | ids | ids | ids | **public** store identifiers |
| `mockEntitled` | false/true | false | false | dev-only skip of the store |
| `verifyAll` | true | false | false | whole-file sha256 where affordable (`N-2`) |
| `logLevel` | debug | info | warn | filters the `[journey]` lines |
| `seedFixtureDir` | `journeys/2026-12-01` | nil | nil | smoke test starting point |

---

## 3. Local development, in full

```bash
# 1. publish into a plain directory (no Cloudflare, no account)
Scripts/journey_publish.py --src out/2026-12-01 --date 2026-12-01
mkdir -p out/v1 && cp -R catalog.json out/v1/catalog
mkdir -p out/v1/journeys && cp -R out/2026-12-01 out/v1/journeys/

# 2. serve it — this is the "REST API" for dev
Scripts/journey_dev_server.py            # http://127.0.0.1:8088/v1/catalog
#    → http://127.0.0.1:8088/v1/catalog
#    → http://127.0.0.1:8088/v1/journeys/2026-12-01/journey.mp4

# 3. run the app
env.target = "dev"        # Solar2D/main.lua
"$HOME/workspace/kwik/kwik-visual-code-CLI/kwik5-CLI/kwik" run .
```

What this deliberately does **not** exercise: the media token, `Access-Control-Allow-Origin`,
`Range` passthrough and the 304 for `catalog`. Those are the Worker's job, and they are tested in
`Server/journey-api` (vitest + miniflare) — a static server cannot stand in for them.

### Real sessions instead of the fixture

`fixtures/sessions/` holds recorded journey sessions — a self-contained HTML report and the MP4 made
from the same run — so the dev lane can be exercised with the real 33 MB article rather than the
two-second test pattern. `Scripts/journey_import_sessions.py` builds them:

```bash
Scripts/journey_import_sessions.py                     # dry run: what would be imported
Scripts/journey_import_sessions.py --import --publish --check
```

* the id is the **MP4's mtime date** (the recording date), so re-importing does not invent a journey;
  two sessions from one day get `-b`, `-c`
* pairs default to `~/GitHub/kwik5-siteground/docs/journey-*.{html,mp4}`; `--from` overrides
* `thumb.jpg` is not copied — the publisher extracts it from the MP4
* folders are published in date order, which matters: every write makes the newest date the catalog's
  `latest`, and the publisher enforces US-1 (**only the latest is free**), so the last one imported is
  free and every earlier one lands in the paid archive
* `fixtures/sessions/` is gitignored: these are real recordings, and the committed fixtures stay tiny

Then serve it with the token on, which is the whole point of doing this locally:

```bash
export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret
Scripts/journey_dev_server.py --require-token
curl -s -o /dev/null -w '%{http_code}\n' localhost:8088/v1/catalog                        # 200
curl -s -o /dev/null -w '%{http_code}\n' localhost:8088/v1/journeys/2026-11-28/journey.mp4 # 403
```

If you want the token path *and* no Cloudflare, run the Worker locally instead — it needs one
explicit flag, because its default is fail-closed:

```bash
cd Server/journey-api
printf 'ALLOW_OPEN_MEDIA=true\n' > .dev.vars      # gitignored, local only
npx wrangler dev --local --port 8787
# apiBase = "http://127.0.0.1:8787/v1", mediaToken = true
```

---

## 4. Worker side (`.dev.vars`, `wrangler.toml`, secrets)

The hostname is part of the app's shipped contract (`DESIGN` §11.0): a custom domain routes to the
Worker so `apiBase` can be re-pointed later without an app release. `OQ-9` resolved the other way —
measured 2026-12-05, the Cloudflare account has **no zones**, so `journeys.kwiksher.com` and
`journeys.stage.kwiksher.com` cannot exist and both targets ship on `*.workers.dev` (account
subdomain `kwiksher`). That removes the re-pointing escape hatch: changing the host later costs an
app release, so it is worth doing the DNS move (or adding `journeys.kwiksher.com` as its own zone)
before a public launch. An R2 public bucket URL is never used either way (`R-50`).

Wrangler environments, not dotenv files, are what separate stage from prod:

```toml
# Server/journey-api/wrangler.toml
name = "journey-api"

[[r2_buckets]]
binding = "BUCKET"
bucket_name = "journey-media"

[env.stage]
[[env.stage.r2_buckets]]
binding = "BUCKET"
bucket_name = "journey-media-stage"
```

| variable | where | dev | stage | prod |
| --- | --- | --- | --- | --- |
| `ALLOW_OPEN_MEDIA` | var | `"true"` (local only) | absent | absent |
| `SIGNING_SECRET` | secret | optional | required | required |
| `POLAR_ACCESS_TOKEN` | secret | optional | sandbox token | live token |
| `POLAR_WEBHOOK_SECRET` | secret | optional | sandbox | live |
| `POLAR_ORGANIZATION_ID` | var | placeholder | sandbox org | live org |
| `APPLE_KEY_ID` / `ISSUER_ID` / `PRIVATE_KEY` | secret | – | sandbox key | live key |
| `PLAY_SERVICE_ACCOUNT_JSON` | secret | – | – | when Android ships (RD-3) |

```bash
wrangler secret put SIGNING_SECRET --env stage
wrangler deploy --env stage
wrangler dev --local            # reads .dev.vars, no secrets in the file's git history
```

Secrets never appear in `wrangler.toml` (it is committed) and never in the app (`N-13`).

---

## 5. Publisher side

The publisher is the only component that holds an R2 credential, and it reads it from the
environment, never from a file in the repo:

```bash
# shell environment (keychain/1Password/clipboard — not a committed file)
export R2_ACCOUNT_ID=…
export R2_ACCESS_KEY_ID=…
export R2_SECRET_ACCESS_KEY=…

Scripts/journey_publish.py --src out/2026-12-01 --date 2026-12-01 --upload --env stage
Scripts/journey_publish.py --check --env prod        # validate only, no upload
```

`--env` picks the bucket (`journey-media-stage` / `journey-media`) and the endpoint; it does not
change the paths inside the bucket, so a stage catalog and a prod catalog are byte-identical apart
from `baseUrl` and `generatedAt`.

---

## 6. Promotion checklist

```
[ ] journey_publish.py --check --env <target> exits 0
[ ] catalog.json in the bucket lists the new id, and `latest` points at a real entry
[ ] curl -I https://<host>/v1/catalog            → ETag present
[ ] curl -I https://<host>/v1/thumbs/<id>.jpg    → 200 without a token  (R-54)
[ ] curl -I https://<host>/v1/journeys/<id>/journey.mp4 → 403 without a token  (R-50)
[ ] app on stage: entitle → download → view → rotate → offline reopen
[ ] app on prod: the same, plus one restore on a clean install
[ ] no new secret appears in `git status`, in the app bundle, or in `wrangler.toml`
```

Stage must be the first place a new journey ever appears. A journey that goes to prod directly has
never been fetched by a real device.
