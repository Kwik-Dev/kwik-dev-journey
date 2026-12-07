# kwik-dev-journey — the Journey Store

A Solar2D + [Kwik 5](https://github.com/Kwik-Dev/kwik5-document) app. It shows one **latest journey**
(a self-contained HTML report and an MP4 recording of the same run), a **paid archive** of older
journeys, and a **full-screen viewer** that plays either file from the device.

Media is not bundled for old journeys: the app fetches a small `catalog.json`, then downloads a
journey's `journey.html` / `journey.mp4` into `Application Support` and verifies size (and sha256
where it is affordable). The bytes come from **Cloudflare R2 behind a Worker**, so paid media fails
closed: no media token, no file.

- One catalogue, many **sets** (Cloud sandbox, Fixtures, …) and **languages** (en, ja).
- Entitlement: `iap_badger` on store builds, Polar licence keys on direct-download builds.
- The app is the client only. Everything that ships media lives in `Scripts/` and `Server/`.

> **What is real today.** The client, the publisher and the dev server work end to end, and the
> Cloudflare Worker is written and **deployed for stage** (`journey-api-stage.kwiksher.workers.dev`,
> bucket `journey-media-stage`) with three routes — catalog, thumbs, token-gated media.
> Not built in that Worker, in rough order of what blocks what:
>
> * **entitlement endpoints** — `POST /v1/entitlement/{polar,apple}` would mint a short-lived media
>   token from a licence key or a StoreKit JWS (`T-7.6`, `T-8.1`); today a token is minted by hand
>   and expires in a year;
> * **rate limits** — nothing counts requests, no `429` (`T-7.4`);
> * **CORS** — no `OPTIONS`, no `Allow-Origin`, so a browser gets `405`: the web viewer cannot use
>   this API yet (`DESIGN` §20);
> * **`If-Range` validation** — `206` is served without checking the validator (harmless while
>   `journeys/` is immutable);
> * **token revocation and expiry** — rotating `SIGNING_SECRET` is the only lever, and it drops every
>   token at once;
> * **a server-side ledger, structured errors, a deploy pipeline** — download state lives only in the
>   device's `index.json`; errors are plain text with no request ids; deploys are a hand-run
>   `wrangler deploy`, with no CI and no custom domain (no zone, `OQ-9`), and production is not
>   deployed;
> * **bucket settings** — private buckets and no `r2.dev` are dashboard-only, asserted by nothing
>   (`R-50`).
>
> The full table, with what each gap blocks, is in
> [`Server/journey-api/README.md`](Server/journey-api/README.md#not-implemented-yet). Read
> [`docs/JOURNEY-STORE-HANDOFF.md`](docs/JOURNEY-STORE-HANDOFF.md) before planning a release.

---

## Why an app, and not only a web app

This repository is a **shop demo**, not a finished store: nothing is for sale, and the purchase
path — StoreKit through `iap_badger`, Polar for the desktop build — is wired but unproven. What *is*
real is the rest of it: pick a journey, download it from a staging bucket on Cloudflare, and it opens
on the device with the network off. That is the point of the demo. A bought journey behaves
differently from a streamed one, and that difference is the shape a business for journey stories
would take. YouTube is the mirror image: streaming is the product there and the download button is a
convenience; here the download is the thing someone would be paying for.

Which is why the client is an app. A store is where that transaction would happen and where the file
would be kept; the web viewer stays a sibling that shares the same API
(`docs/JOURNEY-STORE-DESIGN.md` §20), not a second product.

---

## Contents

| path | what it is |
| --- | --- |
| `Solar2D/` | the app. `main.lua` picks the book (always `journey`) and the **target** |
| `Solar2D/App/journey/` | the Kwik book: `latest`, `latest_landscape`, `archive` pages (exporter output) |
| `Solar2D/custom/journey/` | the store: catalog, downloader, entitlement, header, archive, viewer, env tables |
| `Solar2D/custom/config/env/` | `{dev,stage,prod}.lua` — public identifiers per target, **no secrets** |
| `Scripts/` | `journey_publish.py` (package + upload), `journey_dev_server.py`, `dev_token.py`, `journey_import_sessions.py` |
| `Server/journey-api/` | the Worker contract: bucket layout, routes, the token rule |
| `fixtures/` | tiny committed journeys used by the dev lane and the tests |
| `tests/` | the headless Lua suite (`lua tests/run.lua`) |
| `docs/` | the design, requirements, plan, UI reference, known issues |

---

## 1. Prerequisites

| tool | why |
| --- | --- |
| macOS | the Simulator and the `kwik` CLI are macOS-only today |
| **Solar2D / Corona Simulator** | runs the app. `kwik doctor` finds it |
| **`kwik` CLI** ([kwik5-CLI](https://github.com/Kwik-Dev/kwik5-CLI)) | installs the Kwik modules, writes the project manifest, launches the Simulator |
| Python 3 | the publisher, the dev server, the tests |
| `rclone` (optional) | only if you upload to R2 by hand |
| `wrangler` + a Cloudflare account (optional) | only for stage/production |

```bash
curl -fsSL https://raw.githubusercontent.com/Kwik-Dev/kwik5-CLI/main/install.sh | sh
kwik doctor            # environment, project, release channel
```

## 2. Get a runnable checkout

`.kwik/` (the project manifest, gitignored) and `Solar2D/lua_modules/` (the Kwik plugin, gitignored)
are **not in the repository**, so a plain clone cannot start. `kwik new --force` merges into an
existing directory without overwriting anything and without creating a second commit:

```bash
git clone https://github.com/Kwik-Dev/kwik-dev-journey.git
cd ..
kwik new kwik-dev-journey --force     # writes .kwik/project.json, installs lua_modules + skins
cd kwik-dev-journey

kwik run .                            # Simulator; log: .kwik/logs/simulator.log
kwik run . --follow                   # same, attached to the log
kwik screenshot shot.png              # PNG of the Simulator's screen
```

`kwik run` uses `Solar2D/main.lua`, which sets the book and the target:

```lua
env.book   = "journey"
env.page   = "latest"
env.mode   = "production"      -- device-skin runs: no editor chrome
env.target = "dev"            -- dev | stage | prod   ← the only line a build changes
```

`env.target` selects `custom/config/env/<target>.lua` (API base, bucket's host, Polar mode, product
ids, log level). `custom/journey/config.lua` refuses to boot on a mismatch: a `stage.lua` that
forgot to rename itself, plain `http://` outside dev, or `mockEntitled` in prod.

Every boot prints its geometry and then one line that answers "which environment, and is
gating on?":

```
[journey] boot safe=375x734 at 0,44 · actual=375x812 at -0,-0 · plate=359x684 at 8,52
[journey] boot schema=1 entries=2 entitled=false catalog=pending journeys=5 target=dev provider=apple mediaToken=true
```

**Screenshots and native views.** `kwik screenshot` cannot capture `native.newWebView` /
`native.newVideo` (they are not in the scene graph), so a screenshot of the viewer shows the
backdrop and the chips but not the movie. Use macOS `screencapture -x` for anything containing a
native view, and crop to the Simulator window.

---

## 3. Test locally (no Cloudflare account)

The dev lane is three pieces, and the layout of each matches production one-to-one — which is why the
same client code runs against a folder, a `wrangler dev`, and R2.

```
journey folder (html, mp4, thumb)
        │  Scripts/journey_publish.py
        ▼
out/v1/                    ← byte-identical to the bucket
        │  Scripts/journey_dev_server.py     (or: wrangler dev --local)
        ▼
http://127.0.0.1:8088/v1   ← apiBase for target "dev"
        ▲
        │  the app (env.target = "dev")
```

### 3.1 Build the tree

```bash
# a fixture journey that is already committed
Scripts/journey_publish.py --src fixtures/journeys/2026-01-01 --set fixtures --abbr FX

# real recordings from ~/GitHub/kwik5-siteground/docs/journey-*.{html,mp4}
Scripts/journey_import_sessions.py                       # dry run: what would be imported
Scripts/journey_import_sessions.py --import --publish    # copy + package + catalog
```

Two rules the publisher enforces:

* **`journeys/` is immutable.** Re-publishing an `id` whose bytes changed is refused — a correction is
  a new id. `--force` exists for the dev loop only.
* **The newest journey is the free one**, and it becomes the catalog's `latest`. Import in date
  order; the last one imported is free and everything older lands in the paid archive.

### 3.2 Serve it

```bash
Scripts/journey_dev_server.py                 # http://127.0.0.1:8088/v1/catalog
Scripts/journey_dev_server.py --require-token # media 403 without ?t= (the R-50 rehearsal)
```

`python3 -m http.server` is **not** enough: the client asks for `/v1/catalog` with no extension,
sends `If-None-Match` and expects `304`, and resumes a killed download with `Range`/`If-Range` and
expects `206`. The dev server answers all three.

With `--require-token`, mint a token the way the Worker will:

```bash
export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret
Scripts/dev_token.py --id 2026-01-01 --ttl 31536000     # HS256, sub=id, scope=media
```

`custom/config/env/dev.lua` already carries a long-lived dev token, so the dev lane exercises the
token path by default — a client that stops sending `?t=` fails here rather than silently in
production.

### 3.3 Run the app

```bash
kwik run .
```

Start on `latest`, switch sets with the header bar, tap `ARCHIVE`, tap a row to open a journey,
`STORY` / `VIDEO` to switch surfaces, `CLOSE` to leave. The archive is locked until the store says
otherwise; `mockEntitled = true` in `dev.lua` skips that for a local run of the archive (never ship
it — prod refuses to boot with it).

### 3.4 Scripted gates (how the screenshots are made)

`Solar2D/main.lua` carries commented switches that drive a page or the viewer without a tap: the
Simulator delivers no synthetic taps to Corona objects, so a gate calls the component's own API
(`docs/JOURNEY-STORE-UI.md` §4.2b, `docs/KNOWN-ISSUES.md` §27):

```lua
-- env.journeyAutoNav = "archive"
-- env.journeyAutoArchive = "viewer"        -- open the viewer, then switch to VIDEO
-- env.journeyAutoViewerId = "cloud__en__2026-11-28"
-- env.journeyCapture = "archive.png"
```

Leave them commented for a normal run: an uncommented switch makes every launch a scripted gate.

---

## 4. Tests

```bash
lua tests/run.lua                                  # 98 assertions: paths, catalog, fsm, providers, viewer
python3 Scripts/tests/test_journey_publish.py      # 35 tests: the publisher's contracts
Scripts/journey_publish.py --check                 # prove the whole tree before it ships
kwik doctor                                        # environment + project + release channel
```

The Lua suite runs the real modules against a fake filesystem and a fake Corona (display objects, an
`enterFrame` registry, a video whose clock the test owns). What a screenshot cannot show — listener
counts, what a drag suppresses, what survives `close` — is asserted there. The Simulator half is
`docs/evidence/`.

The Worker's own suite (vitest + miniflare, `T-7.2`) does not exist yet.

---

## 5. Publish content

The publisher writes the bucket layout directly, so publishing is the same operation locally and in
production:

```
out/v1/catalog.json                          ← the one object that is replaced
out/v1/journeys/<set>/<lang>/<id>/meta.json  ← immutable media
out/v1/journeys/<set>/<lang>/<id>/journey.html
out/v1/journeys/<set>/<lang>/<id>/journey.mp4
out/v1/thumbs/<set>/<lang>/<id>.jpg         ← public shop window, outside journeys/
```

```bash
Scripts/journey_publish.py --check                       # validate every journey in the tree
Scripts/journey_publish.py --src out/2026-12-01 --date 2026-12-01 \
    --set cloud --abbr CS --set-title "Cloud sandbox" \
    --base-url https://journey-api.kwiksher.workers.dev/v1   # ← the host the app will call
```

**`--base-url` is per target.** A prod tree published with the dev base URL sends every device to
`127.0.0.1`; `--check` proves roles and sizes, not that the host is right.

Upload is `rclone`, and the credentials are environment-only (never an argument, never a file in the
repo):

```bash
export JOURNEY_RCLONE_REMOTE=r2          # an rclone remote holding the R2 key
export JOURNEY_R2_BUCKET=journey-media   # or journey-media-stage

Scripts/journey_publish.py --upload --dry-run    # prints the three commands
Scripts/journey_publish.py --upload              # refuses to run if --check fails
```

The three commands are deliberate: `journeys/` and `thumbs/` go up with `--immutable` (a path is
never overwritten), and `catalog.json` is the one `copyto` with `Cache-Control: no-cache`.

> `docs/JOURNEY-STORE-ENVIRONMENTS.md` §5 still describes `R2_ACCOUNT_ID` / `R2_ACCESS_KEY_ID` /
> `R2_SECRET_ACCESS_KEY` and a `--env` flag. The shipped script reads
> `JOURNEY_RCLONE_REMOTE` + `JOURNEY_R2_BUCKET` and has no `--env`; trust the script until the doc is
> reconciled.

### Daily journals — the days that were never recorded

A journey is normally a *recorded session*: an HTML report plus an MP4 of the same run. Days with
work but nobody recording left holes, so `Scripts/journey_daily.py` fills them with what the
repository actually has — the day's commits — instead of inventing a session:

```bash
Scripts/journey_daily.py --dry-run                      # one line per day: commits, bytes
Scripts/journey_daily.py --publish                      # dev tree, set `journal`
Scripts/journey_daily.py --out /tmp/stage --base-url https://journey-api-stage.kwiksher.workers.dev/v1
```

* one page per day that has **at least one commit** (a day with none is skipped, not faked;
  `--include-empty` renders it anyway), oldest commit first, `#12` linked to the issue;
* **HTML only** — no `journey.mp4`, because no video was ever recorded. The archive falls back to
  its typographic date block for the thumbnail (R-29), and the latest page drops the movie slot
  entirely instead of showing an empty one;
* self-contained by contract: inline CSS, no scripts, no remote assets; commit links are prose.

GitButler's `GitButler Workspace Commit` merges are bookkeeping, so they are filtered out.

---

## 6. Cloudflare for stage and production

Three targets, one code path — `docs/JOURNEY-STORE-ENVIRONMENTS.md` is the authority, this is the
operational summary.

```
device ── https ──► journey-api.kwiksher.workers.dev        (stage: journey-api-stage.…)
                        │  workers.dev: kwiksher.com is not a Cloudflare zone (AD-16 / OQ-9)
                        ▼
                   Worker journey-api  ── R2 binding ──►  bucket journey-media (private)
                        │                                   bucket journey-media-stage
                        │  /v1/catalog        public, ETag + 304
                        │  /v1/thumbs/…      public, cacheable
                        │  /v1/journeys/…    ?t= required, else 403; HEAD + Range
                        └  /v1/entitlement/…  mints the media token   (not built yet)
```

The bucket has **no public URL** — not `r2.dev`, not a public-bucket domain. The Worker reaches it
through a binding, so there is no key to leak, and the media rule fails closed.

### 6.1 What you create in the dashboard

| thing | stage | prod |
| --- | --- | --- |
| R2 bucket | `journey-media-stage` | `journey-media` |
| public access | **off** (`r2.dev` disabled, no custom domain on the bucket) | **off** |
| Worker | `journey-api-stage` (`wrangler deploy --env stage`) | `journey-api` (default env) |
| host | `https://journey-api-stage.kwiksher.workers.dev` | `https://journey-api.kwiksher.workers.dev` |
| API base in the app | `https://journey-api-stage.kwiksher.workers.dev/v1` | `https://journey-api.kwiksher.workers.dev/v1` |
| custom domain | **not available** — `kwiksher.com` is not a Cloudflare zone | same |

The account has no zones, so `journeys.kwiksher.com` cannot be a Worker custom domain (`OQ-9`,
measured 2026-12-05). Both targets ship on `*.workers.dev`, which is free, TLS-terminated and needs
no DNS — but it removes the "re-point the backend without a release" argument of `AD-16`, because
`apiBase` is baked into the binary. Moving just `journeys.kwiksher.com` to Cloudflare as its own
zone is the upgrade path; doing it before a public launch is much cheaper than after.

### 6.2 The Worker (to be written — Phase 7)

It is written and deployed for stage: `Server/journey-api/{wrangler.toml,src/index.ts,tests/}`, 13
tests against a real Miniflare R2 binding. Three routes are the whole Worker — catalog, thumbs,
token-gated media — so the entitlement endpoints, rate limits, CORS and the deploy pipeline are
still missing; [`Server/journey-api/README.md`](Server/journey-api/README.md#not-implemented-yet)
lists them with what each one blocks. The environment split is wrangler environments, not dotenv
files:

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

No `routes` block: a `custom_domain` entry needs the zone, and there is none.

| variable | kind | dev | stage | prod |
| --- | --- | --- | --- | --- |
| `ALLOW_OPEN_MEDIA` | var | `"true"` (local harness only) | absent | absent |
| `SIGNING_SECRET` | secret | optional | required | required |
| `POLAR_ACCESS_TOKEN` | secret | optional | sandbox | live |
| `POLAR_WEBHOOK_SECRET` | secret | optional | sandbox | live |
| `POLAR_ORGANIZATION_ID` | var | placeholder | sandbox org | live org |
| `APPLE_KEY_ID` / `ISSUER_ID` / `PRIVATE_KEY` | secret | – | sandbox | live |
| `PLAY_SERVICE_ACCOUNT_JSON` | secret | – | – | when Android ships |

```bash
cd Server/journey-api
npm install && npm test                             # 13 routes tests, no account needed
wrangler secret put SIGNING_SECRET --env stage      # never in wrangler.toml, never in the app
wrangler deploy --env stage                         # prints the workers.dev host + version id
wrangler dev --local --port 8787                    # reads .dev.vars (gitignored)
```

`ALLOW_OPEN_MEDIA=true` is the one flag that turns the token check off; it belongs in a local
`.dev.vars` and nowhere else. To exercise the token path locally:

```bash
cd Server/journey-api
printf 'ALLOW_OPEN_MEDIA=true\n' > .dev.vars
npx wrangler dev --local --port 8787
# then: apiBase = "http://127.0.0.1:8787/v1", mediaToken = true
```

### 6.3 Stage before production, always

```bash
# 1. tree, for the stage host
Scripts/journey_publish.py --src out/2026-12-01 --set cloud --abbr CS \
    --base-url https://journey-api-stage.kwiksher.workers.dev/v1
Scripts/journey_publish.py --check

# 2. upload to the stage bucket
export JOURNEY_RCLONE_REMOTE=r2 JOURNEY_R2_BUCKET=journey-media-stage
Scripts/journey_publish.py --upload

# 3. one static media token per journey, until T-7.6 mints them at runtime
Scripts/stage_token.py --id <journey-id> --secret-from .env.stage
Scripts/stage_token.py --check --secret-from .env.stage

# 4. app on stage
#    Solar2D/main.lua: env.target = "stage"   →  kwik run .
```

A journey that goes to prod without a stage pass has never been fetched by a device.

`devTokens` is keyed by the id **in the bucket path** (`2026-12-05`), not the namespaced record key
(`cloud__en__2026-12-05`): the Worker compares the token's `sub` to that path segment, and
`downloader.lua` derives it from the catalog path. The tokens themselves are **not in the
repository** — they are per-deployment tickets, so `stage_token.py` writes the gitignored
`custom/config/env/stage_tokens.lua`, and `stage.lua` loads it when present. Measured loop, 2026-12-05 — `target=stage`,
`catalog=fetched sets=2 journeys=2`, then `meta 839 B / html 1054 B / mp4 17071 B`, all
`verified=true`, `fsm … → complete` (`docs/KNOWN-ISSUES.md` §28, evidence
`docs/evidence/journey-store/stage-archive-real-journeys.png`).

### 6.4 Promotion checklist

```
[ ] journey_publish.py --check exits 0
[ ] catalog.json in its bucket lists the new id, `latest` points at a real entry
[ ] curl -I https://<host>/v1/catalog                    → ETag present
[ ] curl -I https://<host>/v1/thumbs/<id>.jpg            → 200 without a token
[ ] curl -I https://<host>/v1/journeys/<id>/journey.mp4  → 403 without a token
[ ] app on stage: entitle → download → view → rotate → offline reopen
[ ] app on prod:  the same, plus one restore on a clean install
[ ] no new secret in `git status`, in the app bundle, or in `wrangler.toml`
```

The two switches that must never reach a shipped build are `mockEntitled = true` and a missing
`mediaToken`; `prod.lua` has both locked, and the boot asserts them.

### 6.5 What the app needs before a production build

Edit `Solar2D/custom/config/env/prod.lua` (public identifiers only, never a secret):

* `apiBase` — the custom domain.
* `polarOrgId` — the real organisation UUID (it is a placeholder in the repo).
* `products.polar` — the live product id; `products.apple` / `.google` must match the store listing.
* leave `mediaToken = true`, `mockEntitled = false`, `verifyAll = false`, `logLevel = "warn"`.

---

## 7. Build for a device

```bash
kwik icon check                 # sizes, the iOS no-alpha rule
kwik icon install               # copy into Solar2D/ (Icons, launch, splash)

Scripts/device_build.sh prepare # hide two plugin trees that are not Lua — the build compiles them
                                # otherwise ... then press Build ... → restore afterwards
Scripts/device_build.sh status
```

Then in `Solar2D/`:

```lua
-- config.lua: an adaptive stage is for the desktop Simulator; a device build is letterboxed
scale = "letterbox"
```

```lua
-- main.lua
env.mode   = "production"       -- no editor chrome, no Kwik editor
env.target = "prod"             -- or "stage" while testing
```

Whether a purchase is faked is decided by the environment table's `storeDebug` (`R-40`). The
Simulator always fakes; `stage.lua` sets `storeDebug = true`, so the iPad beta can press UNLOCK with
no Apple account (`iap_badger` shows its "debug mode on device" warning, and the log says
`store FAKING PURCHASES`). `prod.lua` keeps it `false` — a shipped build that fakes a purchase hands
the archive to everyone.

Four things in `Solar2D/build.settings` are template defaults and must be fixed before you ship:

| key | now | what it needs |
| --- | --- | --- |
| `android.usesPermissions` | `INTERNET` **enabled** (2026-12-06) | nothing on Android — it was the Android-device blocker: without it every catalog fetch and download fails on device |
| `iphone.plist.CFBundleDisplayName` / `CFBundleName` | `"Kwik-Dev Journey"` / `"KwikDevJourney"` | nothing |
| bundle id | set at build time in Solar2D's dialog | must match the store listing and the ids in `custom/journey/config.lua` (`M.BUNDLE`, `M.PRODUCT`, `M.ITEM`) |
| `com.android.vending.BILLING` | commented | uncomment once Android IAP ships (`OQ-6`) |

Orientations are already right: `portrait`, `landscapeLeft`, `landscapeRight` — `portraitUpsideDown`
is deliberately absent, because it is not a layout this book has.

Build through the Solar2D Simulator's *Build → iOS/Android* as usual, or your CI's Solar2D tooling.
The app is iOS-first; Android is a decision still open (`OQ-6`).

The pages under `Solar2D/App/journey/` are the Photoshop exporter's output — do not hand-edit them.
`kwik new` put the exporter at `UXP/com.kwiksher.kwik5.exporter_PS.ccx`; double-click it once to
install it into Photoshop.

---

## 8. When it breaks

| symptom | cause / fix |
| --- | --- |
| `kwik: . is not a kwik project` | no `.kwik/project.json` — run `kwik new <dir> --force` from the parent (see §2) |
| device build stops in `resources/template/pageX.lua` | the plugin ships Mustache templates named `*.lua`; run `Scripts/device_build.sh prepare` (§7, `KNOWN-ISSUES` §30) |
| iPad: `module '…' not found` | fixed for the plugin and for the vendored libraries, but the class recurs: a device bundle resolves `require(name)` as `name.lu` inside one packed archive, so any module whose name does not match its flattened path is unreachable. `Scripts/archive_audit.py` lists them in a second; `KNOWN-ISSUES` §31 has the six traps |
| blank `latest` page, no error | the page came back from the page cache without its layers re-running (`KNOWN-ISSUES` §22) — fixed in `custom/journey/native_dir.lua`; check you are not on an old build |
| movie/report drawn in the wrong place | native views are centre-addressed and cannot be resized after create (`KNOWN-ISSUES` §19, §23); a rotation rebuilds, it never re-lays-out |
| viewer shows the page behind the movie | the backdrop must cover the **safe** content area, and the page's own chip row is hidden while the viewer is open (`JOURNEY-STORE-UI.md` §4.0, `KNOWN-ISSUES` §26) |
| download 403 in the dev lane | token required: run the dev server with `--require-token` **and** keep `mediaToken = true` in `dev.lua` |
| the paywall stays on screen after a successful purchase | the sheet outlived the purchase: `closeModal()` on grant, plus a stale-sequence guard so a late price answer cannot rebuild it (`KNOWN-ISSUES` §34) |
| a purchased card still says LOCKED | the gate opened but the grid was not told: `stores:setEntitled()` is what recomputes the lock (`KNOWN-ISSUES` §33) |
| download fails with `lastError: "http 403"` on stage | the Worker rejected the media token: `wrangler secret put SIGNING_SECRET --env stage` and the tokens in `stage_tokens.lua` disagree (a rotation invalidates every token already inside an installed build). Re-mint with `Scripts/stage_token.py --id <journey-id> --secret-from .env.stage` after the secret stops moving (`KNOWN-ISSUES` §32) |
| need the device log | `print` reaches the unified log as `NSLog`: `uvx --from pymobiledevice3 pymobiledevice3 syslog live --udid <udid>` (or Console.app's own device view). `devicectl device process launch --console` shows only the Lua loader's `io.stderr`, never a `print` (`KNOWN-ISSUES` §32) |
| store never unlocks in the Simulator | `iap_badger` debug mode fakes the purchase; the inventory file is `journey_store.txt` in `Documents` (`KNOWN-ISSUES` §15) |
| iPad beta needs UNLOCK to work without an App Store account | that is `storeDebug = true` in the env table (`stage.lua`); on a device `iap_badger` shows a "debug mode" alert and the log says `store FAKING PURCHASES` (`R-40`, `KNOWN-ISSUES` §32) |
| catalog fetch fails, app still works | the embedded/bundled journey is the fallback; `catalog=error reason=network` in the boot log is the clue |

The full list is [`docs/KNOWN-ISSUES.md`](docs/KNOWN-ISSUES.md), each entry measured rather than
guessed.

---

## 9. Reading order

1. [`docs/JOURNEY-STORE-REQUIREMENTS.md`](docs/JOURNEY-STORE-REQUIREMENTS.md) — what must be true.
2. [`docs/JOURNEY-STORE-DESIGN.md`](docs/JOURNEY-STORE-DESIGN.md) — how it is built, §4 data contracts,
   §11 security, §12 publishing.
3. [`docs/JOURNEY-STORE-ENVIRONMENTS.md`](docs/JOURNEY-STORE-ENVIRONMENTS.md) — dev / stage / prod.
4. [`docs/JOURNEY-STORE-UI.md`](docs/JOURNEY-STORE-UI.md) — regions, numbers, screens.
5. [`docs/JOURNEY-STORE-PLAN.md`](docs/JOURNEY-STORE-PLAN.md) — tasks, including Phase 7's Worker.
6. [`docs/KNOWN-ISSUES.md`](docs/KNOWN-ISSUES.md) — the traps, with evidence.
7. [`SKILL.md`](SKILL.md) — the book/pipeline contracts (pages, video, ogv, verification gates).

## Contributing

[`CONTRIBUTING.md`](CONTRIBUTING.md) and [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md). Questions about
*using* Kwik belong in the manual: https://github.com/Kwik-Dev/kwik5-document. A vulnerability goes
to [`SECURITY.md`](SECURITY.md), never to a public issue.

## Licence

MIT — see [`LICENSE`](LICENSE).
