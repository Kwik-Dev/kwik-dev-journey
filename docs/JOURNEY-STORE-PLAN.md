# Journey Store — implementation plan

Status: draft v0.1 — 2026-12-01
Requirements: [`JOURNEY-STORE-REQUIREMENTS.md`](JOURNEY-STORE-REQUIREMENTS.md)
Design: [`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md)
UI layout (normative for phases 4–6): [`JOURNEY-STORE-UI.md`](JOURNEY-STORE-UI.md) · [pictures](JOURNEY-STORE-UI.html)
Diagrams: [`JOURNEY-STORE-DIAGRAMS.md`](JOURNEY-STORE-DIAGRAMS.md)

Phases are ordered by dependency, not by size. **A phase is done when its gate passes**, on the
Simulator, with evidence — not when the code is written. Estimates are half-days for one person
familiar with the repo.

---

## 0. Ground rules for the whole effort

| rule | why |
| ---- | --- |
| Never edit `Solar2D/App/**/components/**/layers/*` or page files beyond a prelude line | exporter output, `C-4` / design AD-1 |
| All new Lua lives under `Solar2D/custom/journey/` + two components | `N-12` |
| Every phase updates `docs/KNOWN-ISSUES.md` with what was *measured*, not inferred | repo convention |
| Every phase ends with a log excerpt + OS-level screenshot (`display.captureScreen` cannot see native views, `C-9`) | evidence survives |
| Pure modules stay free of `display.*`/`system.*` so they can be run headless | `N-10` |
| Never put a license key, receipt, JWS or token in `index.json` — provider files only | `R-53` |
| Nothing is committed with a real salt, secret, or receipt in it | §9.1 design |
| Never copy the bookstore's `iap.removeInventoryValue` — v18 only has `removeFromInventory` | design §9.1, `RS-10` |
| Never mutate `env.props` to steer asset dirs; the live table is `Application.get().props` | `C-12` |
| Publisher credentials come from the keychain/environment, Worker secrets from `wrangler secret put`; `.dev.vars` is gitignored | design §12.1, `N-13` |

Working setup:

```bash
cd ~/workspace/kwik/kwik-dev-journey

# dev backend (same URL shape as production)
mkdir -p out/v1 && Scripts/journey_dev_server.py   # /v1/catalog, 304, 206 — see phase 1

# fixture content: a tiny self-contained html + a 2 s clip
mkdir -p fixtures/journeys/2026-01-01
ffmpeg -f lavfi -i testsrc=size=320x180:rate=25 -t 2 -c:v libx264 -pix_fmt yuv420p \
  fixtures/journeys/2026-01-01/journey.mp4
ffmpeg -y -ss 1 -i fixtures/journeys/2026-01-01/journey.mp4 -frames:v 1 \
  fixtures/journeys/2026-01-01/thumb.jpg
```

---

## Phase 0 — Spikes (do not design past these)

Four unknowns decide whether the design survives. Each is ≤ 1 hour, each has a pass/fail and a
documented fallback.

### S-0.1 Web view from Application Support

Put a copy of the baseline HTML in
`APP_SUPPORT/journeys/2026-01-01/journey.html`; from a throwaway component in `didShow`, create
`native.newWebView` and `:request("journeys/2026-01-01/journey.html", system.ApplicationSupportDirectory)`.

* **Pass**: the page renders (title text visible, inline images drawn) and a screenshot shows it;
  **and** the page's own JavaScript runs under `file://` — check whether it touches `localStorage`,
  `fetch`, `XMLHttpRequest` or module imports, because a WKWebView `file://` origin is opaque and
  those can fail or throw where an `https://` page would not (`A-1` is a claim about *assets*, not
  about JS APIs).
* **Fail → ** request relative to `system.DocumentsDirectory` after copying, or use
  `webview:request(url)` with a `file://` absolute URL. Record which one in `KNOWN-ISSUES`.
* Fallback changes only `viewer.lua` + `layers.bind`'s `baseDir` value (design `RS-1`).

### S-0.2 Video from Application Support

Same folder, `native.newVideo(x,y,w,h):load("journeys/2026-01-01/journey.mp4", system.ApplicationSupportDirectory)`.

* **Pass**: `currentTime` advances across three samples (the method used in `KNOWN-ISSUES` §10).
* **Fail → ** `media.newVideo` with an absolute path, or copy into Documents.

### S-0.3 Base-dir switch — compare both modes

Two ways to point the `latest` page at Application Support, and this spike picks one:

* **`layers`** (design §6.2): `native_dir.install()` wraps `layer_web`/`layer_video` so only those
  two layers get a `baseDir`; every other layer keeps the app props.
* **`page`** (design §6.3, the `kwik4tmplt` mechanism): flip
  `require("controller.Application").get().props.systemDir` + `wwwDir`/`assetDir` in the page
  prelude and restore in `didShow`. Whole-page, so it also moves `imgDir`/`spriteDir`/…
* Bind the baseline journey through `journeys/2026-01-01/` in both modes and confirm from the log
  that `layer_web` requested `journeys/2026-01-01/journey.html` and `layer_video` loaded
  `journeys/2026-01-01/journey.mp4` — and that the *other* pages still load their assets.

* **Pass (`layers`)**: latest shows the app-support copy, a page with images is unchanged, no
  `ERROR: video file not found`. This is the default; S-0.3 only has to prove it works.
* **Pass (`page` only, `layers` rejected)**: set `config.sourceMode = "page"` and check that the
  props are back to `Resource` on the next page (add a temporary `bg` image to the latest page
  and confirm it disappears under page mode — that is the constraint the mode carries, `R-49`).
* **Fail (both)** → create the two views ourselves in a component (bigger change: geometry from
  `layerProps`, chips from `fullscreen.lua`).

Record the winner and the evidence in `KNOWN-ISSUES`: the choice is `AD-2`/`AD-12` becoming a
measured fact rather than a preference.

### S-0.4 IAP on the Simulator

`iap.init` with the §9.1 catalogue, `iap.purchase("journey_archive")`, then
`iap.getInventoryValue`, then re-launch and check it is still `true`; then `iap.restore`.

* **Pass**: purchase fake-succeeds, inventory file appears in `APP_SUPPORT` (`journey_store.txt`),
  value survives a restart, restore re-grants.
* Also record what `iap.loadProducts` returns for `localizedPrice` on the Simulator.

**Gate 0**: four entries in `docs/KNOWN-ISSUES.md` (or "passes" notes) + one paragraph stating
which fallback, if any, the design now takes. **If S-0.1 and S-0.2 both fail and the fallbacks
are unacceptable, stop and re-plan the viewer before writing phase 2.**

#### Fixture already staged on this machine (2026-12-01)

Nothing reads it yet — there is no module code — but the tree the spikes need already exists in
the Simulator's sandbox for this project:

```
~/Library/Application Support/Corona Simulator/Solar2D-52B884FC5FD39F0931A9FDCAC6357E5F/Application Support/
  index.json                             schema v1, entitlement.active = true, source "fixture"
  journeys/2026-12-01/
    meta.json                            739 B
    journey.html                          1 687 364 B — the bundled page + a red banner reading
                                          "APPLICATION SUPPORT FIXTURE · journeys/2026-12-01"
    journey.mp4                           28 560 B — 4 s 640×360 testsrc, H.264, no audio
    thumb.jpg                             10 083 B
```

The banner is the point: identical bytes to the bundle would make "downloaded vs bundled"
unprovable. `sha256` and `bytes` in `index.json`/`meta.json` are the real values, so the same
files double as a verification fixture for T-3.2. `meta.date` = folder name = entry id =
`2026-12-01`. Delete the whole sandbox (`index.json` and `journeys/`) before any test that must
start from a clean install; the Simulator recreates `Application Support` on the next run.

---

## Phase 1 — Contracts and publisher (no app code)

Build the server side first so the app has something real to talk to, and so the schema is fixed
before Lua touches it.

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-1.1 | Write `meta.json` + `catalog.json` schemas as a Python dataclass with validation | `Scripts/journey_publish.py` | unit tests for missing title, bad date, duplicate id, empty files |
| T-1.2 | `--src` packaging: probe mp4, make thumb, hash, write meta | same | running on `fixtures/journeys/2026-01-01` produces a valid `meta.json` |
| T-1.3 | Catalog upsert + `latest` + sort + self-contained-HTML assertion | same | `--check` fails on an HTML with `<script src="http…">` |
| T-1.4 | `--upload` via `rclone`/`wrangler` (media no-clobber, catalog replace), credentials read from the environment only | same + `Server/journey-api/README.md` | a dry-run prints the exact commands; staging bucket round-trips; no key appears in `out/`, `catalog.json` or the script; `.gitignore` covers `out/`, `.dev.vars`, `rclone.conf` |
| T-1.5 | Fixture journey + `out/` layout for the dev server | `fixtures/journeys/`, `out/v1/` | `curl localhost:8088/v1/catalog` returns the fixture catalog |

**Gate 1**: `journey_publish.py --check` exits 0 on the fixture tree and non-zero on each of the
seeded faults; a browser at `http://localhost:8088/v1/journeys/2026-01-01/journey.html` shows the
fixture story. **Deliverable: a URL the app can download from.**

---

## Phase 2 — Client foundation

No UI yet; everything observable from the log and `index.json`.

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-2.1 | `config.lua` (endpoints per env, product ids, limits) + `paths.lua` (APP_SUPPORT, mkdir, rename, size, temp names) | `custom/journey/{config,paths}.lua` | `paths` runs headless; a rename of a temp file into `journeys/<id>/` succeeds on the Simulator |
| T-2.2 | `index_json.lua`: load (pcall), atomic save, quarantine, reconcile, schema guard | `custom/journey/index_json.lua` | corrupt file is moved to `index.json.bad` and rebuilt from folders; save survives a kill (checked by hand) |
| T-2.3 | `catalog.lua`: merge, latest id, staleness, view-model rows | `custom/journey/catalog.lua` | unit tests: empty, one entry, duplicate date, newer latest, stale entry |
| T-2.4 | `remote.lua`: catalog GET with `If-None-Match`, per-file download with status/bytes/progress, best-effort public thumbnail fetch into `thumbs/` (`R-54`) | `custom/journey/remote.lua`, `custom/journey/stores.lua` | against the dev server: 200 then 304; a 404 yields `kind="http"`; progress fires; thumbs appear for locked entries too, and a missing thumb leaves the card on its date block |
| T-2.5 | `entitlement.lua` façade + `providers/apple.lua`: iap_badger init, purchase, restore, price; catalogue `onPurchase`/`onRefund` hooks into `unlock_journey_archive`; index cache sync | `custom/journey/entitlement.lua`, `custom/journey/providers/apple.lua` | S-0.4 repeated through the façade; calling the refund hook by hand relocks the UI without a restart; `iap.getInventoryValue("unlock_journey_archive")` is the only Apple gate read (`R-48`) |
| T-2.5b | `providers/polar.lua`: port `kwik5-siteground/Solar2D/license_manager.lua` (activate / validate / deactivate / `OFFLINE_GRACE` / HMAC-bound activation file), plus state → paywall copy | `custom/journey/providers/polar.lua` | sandbox `https://sandbox-api.polar.sh`: activate → GRANTED → relaunch → GRANTED; pull the network → OFFLINE_GRACE for `graceDays`; copy the activation file to another device ID → fails closed (`R-52`) |
| T-2.5c | Provider selection by `system.getInfo("targetAppStore")` (`apple` / `google|amazon` / else `polar`), and one entitlement id across all three | `custom/journey/entitlement.lua` | a desktop build with no store never touches `iap_badger`; the archive renders the same rows whichever provider is active (`R-51`) |
| T-2.6 | `custom/journey.lua` façade + `boot()` wiring in `main.lua` | façade + `main.lua` | launch logs `[journey] boot …`; catalog sync updates `index.json` with no UI change |
| T-2.7 | Vendor nanostores (`lua_modules/` is gitignored) + `setTimeout` shim + `getValue` canary at boot | `custom/journey/vendor/nanostores/`, `custom/journey.lua` | `require("custom.journey.vendor.nanostores")` works on a clean clone; a derived store created from two fresh stores recomputes without error; removing the shim makes the canary fail loudly |
| T-2.8 | Environment targets: `custom/config/env/{dev,stage,prod}.lua` + `config.lua` selection, boot assertions (target match, insecure http refused, `mockEntitled` refused in prod), dev run against `python3 -m http.server` | `custom/config/env/`, `custom/journey/config.lua`, `main.lua` | a dev run logs `env=dev mediaToken=false`; a stage table pasted into `prod.lua` fails at boot; the app lists and downloads from the static server with no Cloudflare account |

**Gate 2**: launch → `[journey] boot schema=1 entries=0 entitled=false catalog=fetched
journeys=1`; `index.json` on disk matches the design §4.3; corrupting the file and relaunching
self-heals.

---

## Phase 3 — Download pipeline

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-3.1 | State machine + FIFO queue, one journey at a time | `downloader.lua` | two `download()` calls run in sequence, log proves it (`R-13`) |
| T-3.2 | Stage → verify (status/bytes/meta parse/sha≤32 MB) → `os.rename` → index record per file, into **Application Support** (`R-62`) | `downloader.lua` | a journey folder after a kill contains only committed files (`R-10`); nothing downloaded ever lands in `Caches`/`Documents`, and an entry survives a simulated cache purge |
| T-3.3 | Retry with `retryDelays`, retryable vs permanent classification | `downloader.lua` | a server returning 500 twice then 200 completes; a 404 fails at once |
| T-3.4 | Cancel via `network.cancel(handle)` + suspend/resume behaviour | `downloader.lua` + `custom/journey.lua` | cancel leaves `pending` and the temp is deleted; simulate suspend, relaunch, card says RETRY |
| T-3.5 | Delete a journey | `downloader.lua` | folder gone, index entry gone, latest falls back to the bundle if it was the downloaded latest |
| T-3.6 | Timeout discipline: 30 s for `meta`/`html`, 120 s for `mp4`; a stalled transfer is retryable, a 403 never clobbers a staged file | `remote.lua` | a server that stalls 40 s mid-`mp4` still completes; a 403 leaves the old `.part` intact and reports `unavailable` |
| T-3.7 | Range resume (`R-58`): `bytes=N-` + `If-Range`, chunk→append in ≤4 MB reads, `bytesDownloaded` in the index | `remote.lua`, `index_json.lua` | kill the app at ~60 % of the 34 MB fixture, relaunch: it fetches only the remainder (log shows `Range: bytes=…` and a 206); republish the object and confirm a 200 restarts at 0 |
| T-3.8 | `fsm.lua`: transition table + pure `next(from,event)`, boot demotion of `downloading`/`verifying`, transition logging, and the doc-parity test against `JOURNEY-STORE-DIAGRAMS.md` | `custom/journey/fsm.lua`, `tests/fsm_spec.lua` | every edge in `M.allowed` fires exactly once in the fixture run; an illegal event logs and drops without corrupting the entry; adding a code edge without the diagram fails the suite |
| T-3.9 | `bt.lua` (~120 lines: SEQUENCE, FALLBACK, CONDITION, ACTION, RETRY, BEST_EFFORT, FOR_EACH_ROLE, blackboard) + `flow/download.lua` as data + event-driven tick + 120 s/30 s watchdog | `custom/journey/bt.lua`, `custom/journey/flow/download.lua` | the fixture run produces the same commit sequence as the imperative version; a stalled `mp4` action is timed out and retried without a `enterFrame` listener; a failed thumb does not fail the journey (`R-60`) |

**Gate 3**: on the dev server, a full fixture journey (meta+html+mp4+thumb) downloads; the log
shows one `result=complete`; `index.json` is `complete`; pulling the network mid-`mp4` and
relaunching shows `pending` and a retry succeeds. Every row of design §14 that can be produced
locally has been produced once.

---

## Phase 4 — Latest binding

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-4.1 | `sourceMode` switch: `layers` (wrap the two classes) and `page` (props flip + restore in `didShow`), `install()` ordering before bootstrap and before `fullscreen.publish` | `custom/journey/native_dir.lua`, `custom/journey/layers.lua`, `custom/journey.lua` | S-0.3 passes from the real module; page mode restores `UI.props` on the next page (`R-49`) |
| T-4.2 | `layers.source()` + `layers.bind()`, prelude line in `latest.lua` | `custom/journey/layers.lua`, `App/journey/latest.lua` (one require line) | downloaded latest renders; deleting it falls back to the bundle with no error |
| T-4.3 | `journeyLatest` component: `ARCHIVE` chip (navigation to the archive page) + "new journey available" affordance + bound-source status | `custom/components/journeyLatest.lua` | the chip sits clear of both native slots in both orientations; `commands.kwik.pageAction:gotoPage("archive", "slideLeft")` really transitions (verified, else use the app's page machinery); the affordance appears only when catalog `latest` ≠ what is bound |

**Gate 4**: `US-7` by hand: download a fixture "latest" whose title differs from the baseline;
go archive → latest; the title changes; delete the download; go archive → latest; the baseline
is back. Log shows `latest source=downloaded` then `latest source=embedded`.

---

## Phase 5 — Archive UI, lock state, paywall

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-5.1 | `journeyArchive` component skeleton: header, scrollView, adaptive grid, **bound to `rows$`** (listen once, gate on `live`), scroll position preserved across re-render | `custom/components/journeyArchive.lua`, `custom/journey/stores.lua` | rotates both ways with no overlap; 0/1/12 rows; a `stores.rows:set` repaint happens without rebuilding the page; scroll offset survives a transition |
| T-5.2 | Card rendering for every state (locked/available/queued/downloading/failed/complete/stale) + `progress$` updating one card in place | same + `archive.lua` view model | each state reproducible with a debug flag; a progress tick moves one bar and does not re-render 12 cards (assert with a render counter) |
| T-5.3 | Tap routing + download confirm above 20 MB + delete on long-press | same | `R-27`, `R-12` |
| T-5.4 | Paywall modal + price + restore link | same | `US-3`, `US-4`, `R-39`, `R-41` |
| T-5.5 | Entitlement event → repaint without rebuild of the whole page | same | unlock is visible in < 1 frame, no restart |
| T-5.6 | Footer: journeys count, on-device bytes, unlock CTA | same | `N-4` visible |

**Gate 5**: `US-2`, `US-3`, `US-4` pass with screenshots: locked grid, paywall, unlocked grid,
downloading with %, failed with RETRY. The archive is reachable from the latest page in one tap
and the latest page is reachable back from the archive in one tap; a non-buyer is never trapped.

---

## Phase 6 — Viewer

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-6.1 | `viewer.open/close` for HTML from APP_SUPPORT, strip geometry from `fullscreen.lua` | `custom/journey/viewer.lua` | `US-6` HTML half |
| T-6.2 | Same for MP4 with autoplay, position preserved across STORY↔VIDEO | same | `US-6` video half |
| T-6.3 | Rotation: destroy/recreate with 150 ms debounce | same | no stretched surface, chips stay in the strip |
| T-6.4 | Guard: refuse partial/failed/missing entries; message instead | same | a deleted-after-download entry says "Removed" |

**Gate 6**: `US-6` end-to-end with OS-level screenshots of the HTML surface, the video surface,
and the chip strip in both orientations. `KNOWN-ISSUES` records the surface behaviour measured
(position loss on recreate, if any).

---

## Phase 7 — Cloudflare backend and publishing

| id | task | files | acceptance |
| -- | ---- | ----- | ---------- |
| T-7.1 | R2 bucket (private, no `r2.dev`/public access) + custom domain + CORS policy | `Server/journey-api/README.md` | `curl -I` shows the headers from design §11.2; an object URL that bypasses the Worker 403s |
| T-7.2 | Worker: `/v1/catalog`, media, HEAD, Range, ETag/304, error shape, id validation, **token check that fails closed** (`R-50`) | `Server/journey-api/src/index.ts`, `wrangler.toml` | vitest+miniflare: 200/304/206/404/400/HEAD; **no token → 403**; `ALLOW_OPEN_MEDIA=true` only in the dev harness |
| T-7.3 | Publish the fixture and one real journey | `Scripts/journey_publish.py` | app pointed at production baseUrl lists both and downloads the fixture |
| T-7.4 | Rate limit + logs (Workers Logs) | Worker | catalog flood returns 429 |
| T-7.5 | `Scripts/dev_token.py`: mint the same HS256 token locally (`sub`, `scope`, `exp`) so the Simulator can download before receipts exist | `Scripts/dev_token.py` | the app downloads with a minted token and 403s with an expired/foreign one |
| T-7.6 | `POST /v1/entitlement/polar`: Worker calls Polar `license-keys/validate`, mints the token. **Here, not in phase 8** — Polar is the only provider a direct build can use, and it is the cheapest to test (sandbox checkout → license key) | `Server/journey-api/src/entitlement/polar.ts` | sandbox key → validate → token → download; an invalid/expired key is 401; `POLAR_ACCESS_TOKEN` never reaches the client |

**Gate 7**: the app, with `config.apiBase = https://journeys.kwiksher.com/v1`, syncs, downloads
and plays a journey published from `out/` with **no app rebuild**; and an unauthenticated `curl`
of a journey file returns **403**, not the file. That is `US-*` acceptance criterion 6 of the
requirements' DoD plus `R-50`.

---

## Phase 8 — Hardening, provider endpoints, Android decision

| id | task | acceptance |
| -- | ---- | ---------- |
| T-8.1 | `POST /v1/entitlement/apple`: verify the StoreKit 2 JWS (signature chain, `bundleId`, `productId`, `inAppOwnershipType`), then mint the token T-7.2 already requires | a real sandbox purchase mints a working token; a forged/replayed JWS is 401; the app's `remote.auth` hook attaches it |
| T-8.1b | Polar **refunds**: `refund.created`/`refund.updated` webhook revokes; verify **both** signature generations (Standard Webhooks for secrets created ≥ 2026-09-08 — Base64 of the `whsec_` suffix — and legacy Polar HMAC for older ones) | a sandbox refund closes the gate on the next validate or webhook; a forged webhook is 401; an endpoint with a legacy secret still verifies |
| T-8.1c | `POST /v1/entitlement/google`: `purchases.products.get` with the service account, `purchaseState`/`acknowledgementState` checks, RTDN voided-purchase revoke | only runs when T-8.3 says Android ships |
| T-8.2 | Storage cap + delete-all + footprint warnings | `N-4` enforced with a message, not a silent refusal |
| T-8.3 | Android spike: Billing-7 plugin + patched adapter inside `providers/google.lua` | a purchase on an internal-testing track succeeds, or the release stays iOS-only with a written decision |
| T-8.4 | iCloud backup finding for iOS (does Application Support bloat the backup?) | measured or explicitly accepted in `KNOWN-ISSUES` |
| T-8.5 | Full `US-1…US-10` run on device (TestFlight, sandbox Apple ID) | evidence set complete; `Known-issues` updated |

**Gate 8**: DoD items 1–8 from the requirements, checked off with links to evidence files —
including one entitlement obtained through **Polar on a direct build** and one through **Apple IAP
on iOS**, both opening the same journey through the same media-token route (`R-51`).

---

## Milestones

| milestone | phases | demo |
| --------- | ------ | ---- |
| **M0 Contracts** | 0, 1 | `curl` the fixture catalog; `--check` fails on a broken journey |
| **M1 Data** | 2, 3 | log + `index.json` show a complete download with no UI |
| **M2 Latest** | 4 | a downloaded latest replaces the bundled one; deleting restores it |
| **M3 Archive** | 5 | locked grid → paywall → purchase → unlocked → download → failed/retry |
| **M4 Viewer** | 6 | open HTML and MP4 from the list, rotate, close |
| **M5 Live** | 7 | publish without a build |
| **M6 Release** | 8 | device pass, gated media, Android decision |

Dependency notes:

* Phase 5 needs T-2.3/T-2.5/T-3.1–3.5 (it only renders state).
* Phase 6 needs phase 3 (nothing to open otherwise) and S-0.1/S-0.2.
* Phase 7 can run in parallel with 5/6 by a second person; it only needs phase 1.
* Phase 8.1 must land **before** a public release if `OQ-2` is "yes".

---

## Traceability — every requirement has an owner

Read this before writing code: if a requirement is not in a row here, it has no task and will be
missed. Grouped, because 61 individually-numbered rows would be a second spec.

| requirements | design | tasks | gate |
| ------------ | ------ | ----- | ---- |
| R-1, R-2, R-5, R-6, R-7 (catalog + index reconcile) | §4.3, §5.3, §5.4 | T-2.2, T-2.3, T-2.6 | 2 |
| R-3, R-4, R-53 (index at root, atomic, no secrets in it) | §4.3 | T-2.2 | 2 |
| R-8, R-9, R-10, R-11, R-12 (folder layout, staging, collisions, delete) | §3, §4.1 | T-2.1, T-3.2, T-3.5 | 3 |
| R-13 … R-19 (queue, verify, retry, progress, logs) | §10.1–§10.6 | T-3.1 … T-3.6 | 3 |
| R-58, R-59, R-60 (resume, ledger, tree) | §10.7, §10.8, §10.9 | T-3.7, T-3.8, T-3.9 | 3 |
| R-57, N-14 (size cap) | §10.7, §4.2 | T-3.1 | 3 |
| R-20 … R-23 (latest resolution + override) | §6.2–§6.4 | T-4.1, T-4.2, T-4.3 | 4 |
| R-49 (base-dir switch is a pair, page-scoped) | §6.3 | T-4.1 | 4 |
| R-24 … R-29, N-15 (list, states, binding) | §7.2–§7.5 | T-5.1 … T-5.6 | 5 |
| R-54 (public thumbs, separate cache) | §4.3, §11.4 | T-2.4, T-5.2 | 5 |
| R-30 … R-34 (viewer) | §8.1–§8.4 | T-6.1 … T-6.4 | 6 |
| R-35 … R-43, R-48, R-61 (purchase, restore, hooks, charge once) | §9.1–§9.5, §9.8 | T-2.5, T-2.5b, T-5.4, T-8.1, T-8.1b | 5, 8 |
| R-51, R-52 (provider-agnostic gate, Polar license) | §9.7 | T-2.5b, T-2.5c | 2 |
| R-55, R-56 (catalog is authoritative; tolerate newer) | §4.2 | T-2.3 | 2 |
| R-44 … R-47 (dev affordances, env targets) | §5.3, ENVIRONMENTS | T-2.6, T-2.8, T-7.5 | 2, 7 |
| R-50 (media fails closed) | §11.4 | T-7.2 | 7 |
| N-1 … N-13, C-1 … C-13 | the design sections each cites | spikes S-0.1 … S-0.4 + gates | 0 |

---

## Effort (rough, one person)

| phase | half-days |
| ----- | --------- |
| 0 spikes | 2 |
| 1 publisher | 2 |
| 2 foundation (incl. providers, env targets, vendoring) | 4.5 |
| 3 downloader (incl. Range resume, FSM ledger, tree) | 5.5 |
| 4 latest binding | 1.5 |
| 5 archive UI | 4 |
| 6 viewer | 2.5 |
| 7 backend (incl. Polar mint) | 3.5 |
| 8 hardening (Apple + refunds + Android spike) | 3–5 (billing spike is the wide part) |
≈ 27–29 half-days of implementation (phase 8's billing spike is the range), +3 for evidence
passes, the device run and one provider retest.

---

## Roadmap after v1

Deferred on purpose, each with the condition that should start it. Nothing here is a "nice to
have that might happen": if the trigger fires, the item goes into a plan with the same gate
discipline as phases 0–8.

| id | item | why not v1 | trigger to start | effort |
| -- | ---- | ---------- | ---------------- | ------ |
| **RD-1** | **B — chunk manifest + resumable chunked downloader** (`DESIGN` §10.7): 8 MB parts, per-part `sha256`, `chunks` role in catalog + index, append loop, `system.CachesDirectory` storage, "may be evicted" UX | a journey today is ≤ 34 MB and Range-resume (`R-58`) already covers retries; chunking costs publisher work, storage and a schema change for no gain at this size | **any published journey would exceed 200 MB** (`N-14`), or per-part integrity becomes mandatory, or parallel fetches are actually wanted | 4 |
| RD-2 | Web viewer with Polar accounts + KV sessions (`DESIGN` §20) | it is a separate deliverable (browser, accounts, magic links), not a client task; the API already carries its four constraints | first web delivery of the journey page | 4–5 |
| RD-3 | Android: Billing-7 plugin or patched `iap_badger` adapter + Play Developer API verification (`T-8.3`, `T-8.1c`) | `C-6`: `iap_badger` v18 targets Play Billing 5, rejected since 2025-08-31 | an Android release date exists, or an internal-testing track is requested | 5–8 (plugin work unknown) |
| RD-4 | Per-install watermarking (server-side transcode stamping the fetch) | buyers re-sharing files is not solvable by DRM, and the archive does not earn enough to justify a transcode farm | redistribution becomes measurable (a leaked URL that keeps being re-fetched, or a shared file seen in the wild) | 3 |
| RD-5 | Auto-resume of an interrupted download queue on relaunch (instead of "RETRY") | needs `R-58` in the field first to be useful | `US-9` retries turn out to be common in real use | 1 |
| RD-6 | **Widen** the nanostores layer beyond the archive grid (viewer state, latest bar, paywall) — the grid binding itself is v1 (`DESIGN` §7.3, T-5.1/T-5.2) | the grid is the only place with real derive-and-repaint fanout today; widening it elsewhere adds a dependency for nothing yet | a second screen starts hand-rolling derive-and-repaint (`N-15` violated somewhere other than the grid) | 1–1.5 |
| RD-7 | Extend the v1 tree runtime (`DESIGN` §10.9) to a **guided multi-journey policy**: batch download, cellular consent, stop-on-low-space, resume the batch | the tree exists for the single-journey procedure in v1; there is still no multi-step user flow to model | the product asks for "download everything / resume the batch" (OQ-14) | 2–3 (runtime already exists) |
| RD-8 | Server-side ledger (`KV`/`D1`): identity, per-journey ownership or balances, idempotent spend, refund adjustment | **not planned** — `OQ-15` decided one non-consumable unlock (`AD-15`), which needs no ledger. It stays here only because it is the biggest hidden cost of any future metered model: the token scope would stop being "all ids" | the model itself changes (credits, or per-journey ownership held server-side) | 3–4 |
| RD-9 | Content protection at rest (`JOURNEY-STORE-OPTIONS.md` §4): **9a** archive+AES the bundled baseline; **9b** decrypt paid media into `CachesDirectory` on play with a per-install key. Candidate module: BinaryArchive (MIT, AES-256-CBC, non-image files must be extracted) | no leak has been observed, and encryption cannot prevent copying a file that must exist on disk to play — it only shortens the window. `RD-4` (watermarking) is the mechanism that survives a copied file | a leak is observed, the free-tier baseline gets reposted, or store review asks about content protection. Start with **9a** (2 half-days), decide on 9b after spike `S-O-3` | 2 (9a) / 5–7 (9b) |

Deliberately **not** on this roadmap: client-side DRM, encrypted HLS, presigned S3 URLs baked into
the app, a per-user content library service. Each either ships a secret or costs more than the
product (`DESIGN` §13, `AD-9`, `N-13`).

---

## Risk watch (from the design)

| risk | first appears in | check |
| ---- | ---------------- | ----- |
| `RS-1` web view base dir | phase 0 | S-0.1 |
| `RS-2` video base dir | phase 0 | S-0.2 |
| `RS-3` Android billing | phase 8 | T-8.3 |
| `RS-4` iCloud bloat | phase 8 | T-8.4 |
| `RS-9` index/disk drift | phase 2/3 | corrupt + kill tests in gates 2/3 |
| `RS-10` `removeInventoryValue` does not exist | phase 2 | T-2.5 refund path |
| `RS-11` page mode leaves `systemDir` flipped | phase 0/4 | S-0.3 second pass, T-4.1 restore check |
| `RS-12` open media = free archive + App Review 3.1.1 | phase 7 | T-7.2 no-token 403, T-7.5 token mint |

---

## Definition of done (mirrors requirements §11)

```
[ ] US-1  latest renders offline from the bundle
[ ] US-2  archive lists every journey, locked, with price
[ ] US-3  purchase unlocks without restart, persisted
[ ] US-4  restore on a clean install
[ ] US-5  sequential download with progress, GET → PLAY
[ ] US-6  viewer HTML + MP4, close, rotate
[ ] US-7  downloaded latest replaces the bundle; delete restores it
[ ] US-8  offline list + offline playback from cache
[ ] US-9  kill/suspend mid-download → pending → retry succeeds
[ ] US-10 index.json + [journey] log explain every failure
[ ] index.json and journeys/ agree, both directions
[ ] publisher → app with no rebuild
[ ] journey_publish.py --check + Worker tests green in CI
[ ] an unauthenticated GET of a journey file is 403 (R-50), and the bucket has no public URL
[ ] evidence: 8 screenshots + 1 full-download log excerpt in docs/evidence/journey-store/
```

Do not mark the feature shipped on "it builds" or "the log looks right": the native surfaces are
invisible to `display.captureScreen`, so an OS-level screenshot is the only proof (`C-9`).
