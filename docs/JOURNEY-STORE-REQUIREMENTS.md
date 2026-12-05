# Journey Store — requirements

Status: draft v0.1 — 2026-12-01
Target: `kwik-dev-journey` (Solar2D + Kwik 5, book `journey`)
Companion documents: [`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md),
[`JOURNEY-STORE-PLAN.md`](JOURNEY-STORE-PLAN.md), [`KNOWN-ISSUES.md`](KNOWN-ISSUES.md)

This document states **what** must be true, not how it is built. Every requirement carries an
id (`R-…`, `N-…`, `C-…`, `OQ-…`) cited by the design and the plan.

---

## 1. Purpose

The app already shows one *journey*: a self-contained HTML page and an MP4 clip of the same
story, bundled in `Solar2D/App/journey/assets/www` and `…/assets/videos`.

This feature turns that single page into a **paid archive**:

* the newest journey stays free and always viewable;
* older journeys are listed on an archive page that is **unlocked by one in-app purchase**;
* each journey (HTML + MP4) is **downloaded on demand** from a Cloudflare-hosted bucket through a
  small REST API, stored under the app's Application Support folder, and played from there;
* a **newer** latest journey can be downloaded too, and replaces the bundled one on the latest
  page;
* IAP is driven by the **`iap_badger`** library already vendored at
  `Solar2D/lua_modules/iap_badger.lua` (the one the Kwik 5 bookstore uses), wrapped in our own
  **custom Kwik module** — the bookstore model/page is *not* used.

## 2. Scope

### 2.1 In scope (v1)

| # | Area | Included |
| - | ---- | -------- |
| 1 | Latest page | bundled baseline, override by a downloaded newer latest |
| 2 | Archive page | list of all journeys, lock state, download state, tap to view |
| 3 | Viewer | full-screen HTML and MP4 of a downloaded journey, with way back |
| 4 | IAP | one non-consumable product, purchase, restore, offline entitlement cache |
| 5 | Downloader | sequential (one at a time), retry, integrity check, atomic commit |
| 6 | Local storage | `index.json` at Application Support root, one folder per journey named by `meta.date` |
| 7 | Backend | R2 bucket + Cloudflare Worker serving the REST API |
| 8 | Tooling | publisher script that builds `meta.json` + `catalog.json` and uploads |

### 2.2 Out of scope (v1)

* Streaming playback straight from the network (`native.newVideo` + `media.RemoteSource`).
* DRM and encryption at rest: evaluated as roadmap `RD-9` (`JOURNEY-STORE-OPTIONS.md` §4), not v1.
  Platform reality: a file must exist on disk to play, so "protection" is a shorter window, not a
  lock.
* Accounts, cross-device sync of *downloads*, server-side user library.
* Subscriptions, consumables, bundles, per-journey purchases.
* Android public release (blocked — see `C-6`); the code path exists but is not shipped.
* Analytics beyond local log lines; no third-party SDKs.
* Content authoring inside the app; journeys are produced by the existing report pipeline.

---

## 3. Glossary

| Term | Meaning |
| ---- | ------- |
| **journey** | One published story: an HTML page + an MP4 + `meta.json` (+ optional thumbnail). |
| **latest** | The newest journey. Ships inside the app bundle as a *baseline*; can be superseded by a downloaded one. |
| **archive** | Every published journey, oldest to newest, listed on the archive page. |
| **catalog** | The server-side list of what is available (`catalog.json`, served by the REST API). |
| **index** | The client-side record of what has been downloaded (`index.json`, Application Support root). |
| **entitlement** | The single non-consumable IAP that unlocks the archive. |
| **baseline** | The latest journey compiled into the app (`assets/www/journey-cloud-sandbox.html`, `assets/videos/journey-cloud-sandbox.mp4`). |
| **APP_SUPPORT** | `system.pathForFile("", system.ApplicationSupportDirectory)` — the writable Application Support folder. |
| **entry** | One journey as the client knows it: catalog fields + local download status. |

---

## 4. Personas

| Persona | Wants |
| ------- | ----- |
| **Free reader** | See the current journey without paying; understand that older ones exist and what unlocking costs. |
| **Buyer** | Pay once, get every past journey, now and in future; keep them available offline. |
| **Returning buyer** | Reinstall on a new device and get the archive back with *Restore purchases*. |
| **Support engineer** | Read one JSON file and one log line per download and know exactly what happened. |
| **Publisher (us)** | Drop a journey folder in a bucket and have it appear in the app, without shipping a build. |

---

## 5. User stories and acceptance criteria

Each story is a release gate; the ids are referenced by the plan.

### US-1 — Free reader sees the latest journey
Given a fresh install, when the app opens on the `latest` page, then the bundled HTML and MP4
are shown, no purchase is required, and no network call is needed.

**AC** the page renders with the device in airplane mode; the movie plays; the `FULL` chips still
work (existing behaviour); no paywall appears.

### US-2 — Free reader discovers the archive
Given a free reader, when they open the archive page, then they see every journey from the
catalog (date, title, thumbnail or date block), each marked **locked**, and a single **Unlock**
call to action with a price.

**AC** the list is populated before purchase from the catalog (cached if offline); a locked card
shows no HTML/video; tapping one opens the paywall, not the viewer.

### US-3 — Purchase unlocks immediately
Given the paywall is open, when the store reports a successful purchase, then the archive list
loses every lock **without restarting the app**, the purchase is persisted, and the
confirmation toast appears once.

**AC** `index.json → entitlement.active == true`; a journey can be downloaded right away;
cancelling or failing the purchase leaves the app exactly as before (still locked, no toast).

### US-4 — Restore on a new device
Given an existing buyer on a new install, when they use **Restore purchases**, then the archive
unlocks and the list is shown again.

**AC** restore works with no prior local inventory file; a failed/empty restore explains itself
("No purchase found for this account") and leaves the app locked.

### US-5 — Download one journey
Given an unlocked archive, when the reader taps **GET** on a journey, then that journey's
`meta.json`, `journey.html` and `journey.mp4` are downloaded **sequentially, one journey at a
time**, with visible progress, and the card becomes **PLAY** when done. (Its artwork was already
cached at catalog sync — thumbnails are public and never part of a download, `R-54`.)

**AC** byte counts match the catalog; the files appear under `APP_SUPPORT/journeys/<id>/`; the
index records `status = "complete"`; a second GET while one is running is queued or refused with a
clear message, never run in parallel.

### US-6 — View a downloaded journey
Given a downloaded journey, when the reader taps **PLAY**, then the story (HTML) opens
full-screen, and a **VIDEO** control switches to the MP4 of the same journey, and **CLOSE**
returns to the list — including in landscape on both orientations.

**AC** HTML is served from Application Support, not from the bundle; the video plays from the
same folder; the close control is always reachable (never covered by the native view); rotating
keeps the surface filling the screen and the controls in the reserved strip.

### US-7 — Latest can be replaced by a newer one
Given a catalog whose `latest` is newer than the baseline, when the reader downloads it from the
latest page (or from the archive), then after it completes the latest page shows the
**downloaded** HTML and MP4 instead of the bundled ones.

**AC** resolution order is downloaded-complete → bundled; the bundled fallback still works if the
download is deleted or corrupt; the switch happens on the next page build (documented, not a
live swap).

### US-8 — Works offline
Given no network, when the app opens, then downloaded journeys still open, the archive list is
rendered from the cached catalog, and a non-blocking "offline" indicator is shown; no modal
error blocks the reader.

**AC** every download entry already `complete` opens with the network off; catalog sync failure
never clears or corrupts the index.

### US-9 — Interrupted downloads recover
Given a download interrupted by app suspension, network loss or a crash, when the app is next
running, then the entry is marked `pending` (never `complete`), no half-written file is ever
played, and retrying starts that journey again from the beginning.

**AC** a killed process leaves no playable file (`journey.html` / `journey.mp4`) that is not fully
downloaded and verified; the next sync/retry succeeds without manual cleanup.

### US-10 — Support can diagnose
Given any failure, when support reads `APP_SUPPORT/index.json` plus the log, then the failing
entry, its last error, the URL, HTTP status and byte counts are visible.

**AC** log lines are prefixed `[journey]` and machine-greppable (see `R-19`).

---

## 6. Functional requirements

Priorities: **M** = must (release blocker), **S** = should, **C** = could.

### 6.1 Catalog and index

| id | pri | requirement |
| -- | --- | ----------- |
| R-1 | M | The app SHALL fetch the catalog from a REST endpoint and cache it in `index.json`. |
| R-2 | M | Catalog sync SHALL be conditional (`ETag` / `If-None-Match`) and SHALL be safe to call on every app start. |
| R-3 | M | `index.json` SHALL live at the **root** of Application Support and SHALL be the app's record of downloadables. |
| R-4 | M | `index.json` SHALL be written atomically (temp file + rename) and SHALL never be left truncated by a crash. |
| R-5 | M | On start the app SHALL reconcile `index.json` against the folder tree: adopt folders it does not know, demote entries whose files are missing. |
| R-6 | M | A corrupt or unreadable `index.json` SHALL be quarantined (`index.json.bad`) and rebuilt by scanning, never deleted silently. |
| R-7 | M | The index SHALL carry `schemaVersion`; unknown future versions SHALL be treated as read-only and reported, not migrated blindly. |

### 6.2 On-disk layout

| id | pri | requirement |
| -- | --- | ----------- |
| R-8 | M | Each journey SHALL live in its own folder **named from `meta.id`** under `APP_SUPPORT/journeys/`. `id` equals `date` (`YYYY-MM-DD`) unless `R-11` forced a suffix, so the normal case is still a date-named folder. |
| R-9 | M | A journey folder SHALL use fixed file names: `meta.json` and `journey.html` **required**, `journey.mp4` **optional** (a text-only journey is a valid journey). Thumbnails SHALL NOT live in the journey folder (`R-54`). An entry is `complete` only when its required roles are present and verified. |
| R-10 | M | Downloads SHALL be staged under a non-playable name (Temporary Directory, or `<file>.part` inside the journey folder when the two are on different volumes) and renamed into place only after verification, so a journey folder is either absent, partial-but-recorded, or complete. |
| R-11 | M | Two journeys with the same date SHALL NOT share a folder. A collision SHALL be resolved as `<date>-2`, `<date>-3` and recorded in `meta.id`; the app keys everything by `id`, never by date alone. |
| R-12 | S | The reader SHALL be able to delete a downloaded journey (freeing its bytes) without touching the bundled baseline. |

### 6.3 Download

| id | pri | requirement |
| -- | --- | ----------- |
| R-13 | M | Downloads SHALL be **sequential**: at most one journey downloading at a time, fetched file by file. |
| R-14 | M | Each file SHALL be verified before it is committed: HTTP success, byte count equal to the catalog, and `sha256` when the digest is available on the device. |
| R-15 | M | A failed file SHALL be retried up to N times with backoff (N ≥ 3) when the failure is retryable (timeout, 5xx, short read); non-retryable failures (4xx, digest mismatch) SHALL fail immediately with a specific message. |
| R-16 | M | Download progress SHALL be observable per journey (percent, bytes) and per file, throttled to at most one UI update per ~100 ms. |
| R-17 | S | The reader SHALL be able to cancel an in-flight download; the partial state SHALL be discarded and recorded as `pending`. |
| R-18 | S | A disk-full failure SHALL be surfaced as its own message (`Not enough space`), distinct from network and integrity failures, and the entry SHALL remain retryable. A pre-flight free-space check is NOT required: Solar2D exposes no free-space API. |
| R-19 | M | Every download attempt SHALL log one line: `[journey] dl id=<id> role=<meta|html|mp4|thumb> status=<n> bytes=<got>/<want> ms=<n> result=<ok|retry|fail>` plus a final `[journey] dl id=<id> result=<complete|failed> reason=<…>`. `role=thumb` logs the public art cache fetch (`R-54`), which never affects an entry's `status`. |

### 6.4 Latest binding

| id | pri | requirement |
| -- | --- | ----------- |
| R-20 | M | The latest page SHALL resolve its HTML and MP4 in this order: (1) downloaded entry that is `complete` **and** is the catalog's `latest`; (2) bundled baseline. |
| R-21 | M | A downloaded latest SHALL be read from `APP_SUPPORT/journeys/<id>/`, not copied over the app bundle (the bundle is read-only on device). |
| R-22 | S | When the catalog's `latest` is newer than what the page is showing, the latest page SHALL offer (not force) a download. |
| R-23 | C | The latest page MAY show a "new journey available" badge driven by the catalog. |

### 6.5 Archive listing

| id | pri | requirement |
| -- | --- | ----------- |
| R-24 | M | The archive page SHALL list every journey in the catalog, newest first, with date, title, and a state: locked / available / downloading (with %) / failed / downloaded. |
| R-25 | M | The list SHALL be fully usable with touch only (min 44×44 px targets), readable in portrait and landscape, and scrollable when it overflows. |
| R-26 | M | Locked state SHALL be visually unambiguous (lock badge, dimmed thumbnail) and SHALL be driven only by the entitlement, never by the catalog. |
| R-27 | M | Tapping a locked journey SHALL open the paywall; tapping a downloaded one SHALL open the viewer; tapping a not-yet-downloaded unlocked one SHALL start its download (with a confirm if it is large). |
| R-28 | S | The list SHALL expose Refresh (catalog sync) and Restore purchases. |
| R-29 | S | A missing thumbnail SHALL fall back to a typographic date block, with no layout jump when the thumb arrives later. |

### 6.6 Viewer

| id | pri | requirement |
| -- | --- | ----------- |
| R-30 | M | The viewer SHALL open a downloaded journey's HTML and MP4 from Application Support, offer switching between the two, and close back to the archive. |
| R-31 | M | Controls SHALL remain reachable while a native web/video view is on screen (a reserved strip, per the measured constraint in `KNOWN-ISSUES` §3–§5). |
| R-32 | M | The viewer SHALL fill the screen minus the control strip, and SHALL survive rotation (re-creating the native view if that is what the platform requires). |
| R-33 | S | The viewer SHALL remember the last journey opened and restore list scroll position when closed. |
| R-34 | C | The viewer MAY remember per journey whether HTML or video was last used. |
| R-30a | M | The movie view SHALL show a seekbar that reflects real playback position, scrub on drag without snapping back under the finger, and a play/pause control that acts from the current position. |
| R-30b | M | The movie view SHALL show elapsed and total time, park its controls when the viewer switches to HTML, and offer a restart once the clip ends; no timer, listener or control SHALL outlive the viewer. |

### 6.7 Purchase, restore, entitlement

| id | pri | requirement |
| -- | -- | ----------- |
| R-35 | M | On platforms with an app store, IAP SHALL be implemented with `iap_badger`, driven by a single **non-consumable** catalogue product that unlocks the archive **including journeys published after the purchase**; on builds without a store, entitlement SHALL use Polar license keys (`R-52`). |
| R-36 | M | The product id SHALL be configurable per store (`apple`, `google`, `amazon`) in one place, and SHALL name a product that exists in App Store Connect / Play Console. |
| R-37 | M | Purchase and restore SHALL both be reachable from the archive page, and both SHALL update the UI without a restart. |
| R-38 | M | Entitlement SHALL be cached in `index.json` (with a timestamp and source) so the archive opens offline for a known buyer. |
| R-39 | M | Cancelled and failed purchases SHALL be distinguished, SHALL not grant access, and SHALL not leave a spinner on screen. |
| R-40 | M | On the Simulator the purchase SHALL run in `iap_badger` debug mode. On device it SHALL use the real store, **except** when the build's environment table sets `storeDebug = true` — the beta lane, where `iap_badger` fakes the purchase so a tester needs no App Store account. `prod` SHALL keep `storeDebug = false` (KNOWN-ISSUES §32). |
| R-41 | S | Restore SHALL be idempotent and safe to press repeatedly. |
| R-42 | S | A purchase that the store reports but that fails local persistence SHALL still unlock the running app and log loudly (never "paid but locked in the same session"). |
| R-43 | C | The paywall SHOULD show the store's localized price when available, otherwise a neutral label. |
| R-48 | M | Entitlement SHALL be granted and revoked through the catalogue's `onPurchase` / `onRefund` hooks into one inventory item, so purchase, restore and refund all land on the same gate with no separate bookkeeping. |
| R-49 | S | Any base-directory switch performed for a page SHALL set the base dir and every asset prefix together, SHALL be scoped to that page, and SHALL be restored afterwards, so a later page cannot inherit the wrong one. |
| R-50 | M | Media SHALL fail closed: a request without a valid, short-lived, journey-scoped token SHALL be refused (403), and the bucket SHALL NOT be publicly readable. Open media SHALL be possible only behind an explicit development flag that is never set in a deployed Worker. |
| R-51 | M | The entitlement gate SHALL be provider-agnostic: one entitlement id and one media token regardless of whether the proof came from Apple, Google or Polar; only the provider module and the `/v1/entitlement/<provider>` endpoint SHALL differ. |
| R-52 | S | On builds with no app store (macOS direct, Windows, web) the app SHALL entitle through a Polar license key with per-install activation, offline grace, deactivation, and a visible state (`expired` / `revoked` / `usage exceeded`) rather than a bare boolean. |
| R-53 | M | `index.json` SHALL NOT contain a license key, receipt, JWS or download token. Only the provider name, state, activation id and timestamps are recorded there; the key itself lives only in the provider's own HMAC-wrapped file (`polar_activation.json`). |
| R-54 | M | Thumbnails SHALL be served from a public path outside the paid bundle (`/v1/thumbs/<id>.jpg`) and cached by the client at `APP_SUPPORT/thumbs/<id>.jpg`, fetched best-effort on catalog sync for every entry (locked included), never inside a journey folder and never part of a download's `status`. |
| R-55 | M | The catalog SHALL be authoritative for listing: an entry missing from the catalog is hidden from the archive (not deleted from disk, and never auto-re-downloaded). |
| R-56 | S | The client SHALL tolerate a newer catalog: unknown fields and unknown file roles are ignored, and a catalog whose `schemaVersion` is newer than supported is still listed (without downloading) rather than discarded. |
| R-57 | M | Downloads SHALL honour a published size cap (`N-14`): an entry above it SHALL be shown but marked unavailable with an explanation, never partially downloaded. |
| R-58 | S | An interrupted download SHALL resume from the bytes already on disk when the server supports ranges (`Range` + `If-Range`), rather than restarting at zero; a changed object SHALL restart cleanly. |
| R-59 | M | Entry state changes SHALL be driven by one explicit transition table with a pure, testable transition function; an illegal transition SHALL be logged and dropped, never applied. The table is the persisted ledger, not the work driver. |
| R-60 | M | The download work itself SHALL be expressed as data — ordered roles, retry with backoff, best-effort optional roles — driven by events (network completion, retry timer, boot/resume), never by a per-frame loop; an action that stalls SHALL be timed out by a watchdog and handed to the retry policy. |
| R-61 | M | A journey SHALL be charged to a user **at most once**, ever: re-download, delete-then-refetch, reinstall and device change SHALL never cost the user again. |
| R-62 | M | Downloaded bytes SHALL be stored durably in Application Support and SHALL NOT live in a purgeable cache; only reconstructible intermediates (a decrypted playback copy, a re-fetchable large artifact) may use the caches directory, and `system.DocumentsDirectory` SHALL NEVER hold paid content. |

### 6.8 Dev / test affordances

| id | pri | requirement |
| -- | -- | ----------- |
| R-44 | M | The API base URL SHALL be configurable per target (`dev`, `stage`, `prod`) so the app can point at a local static server for development and at Cloudflare elsewhere; a mismatched or insecure target SHALL fail at boot rather than at first request. |
| R-45 | M | A debug action SHALL reset local state (index + `journeys/`) and SHALL be reachable only in development/debug mode. |
| R-46 | S | A fixture journey (tiny HTML + 2-second MP4) SHALL exist so download/view tests do not need 34 MB of content. |
| R-47 | S | The app SHALL log the resolved latest source (`embedded` / `downloaded <id>`) at page build. |

---

## 7. Non-functional requirements

| id | requirement | target |
| -- | ----------- | ------ |
| N-1 | Startup cost of the module | ≤ 50 ms added before first frame on the Simulator; no network on the critical path |
| N-2 | Memory during download | no whole-file buffering of the MP4; digest verification may read a file whole only if its size ≤ 32 MB, otherwise skip (size check stays mandatory) |
| N-3 | UI thread | no busy loop; progress updates throttled; all network via `network.download` |
| N-4 | Disk | a **soft** budget of ~500 MB: warn (and offer delete) as the footprint approaches it, but never refuse a download the user asked for; the list always shows the footprint |
| N-5 | Robustness | any single corrupt/missing file degrades one card, never the app |
| N-6 | Portability | iOS + macOS Simulator in v1; Android code path present but gated (`C-6`) |
| N-7 | Localisation | all user-facing strings in one table (`en`, `ja`); content language comes from `meta.language` |
| N-8 | Accessibility | min 44 pt targets, ≥ 4.5:1 text contrast, no colour-only state (icon + text) |
| N-9 | Privacy | no identifiers leave the device in v1; no third-party calls |
| N-10 | Testability | pure modules (`paths`, `index_json`, `catalog`, `format`) require no Solar2D globals and are unit-testable outside the Simulator |
| N-11 | Observability | the `[journey]` log prefix and the index file are the whole diagnostic surface |
| N-12 | Maintainability | generated Kwik files are not edited; all new code lives under `Solar2D/custom/` (plus `build.settings` if a plugin is needed) |
| N-13 | Secrets | the app binary contains no server credential — no Cloudflare API token, no R2 key, no signing secret; only public identifiers, URLs and the (non-boundary) inventory salt |
| N-14 | Content size | a journey's total `bytes`, as published, SHALL stay ≤ 200 MB; anything larger is a *large artifact* with a resumable chunked downloader (design §10.7, roadmap `RD-1`), not a journey |
| N-15 | List binding | the archive list SHALL render from one data source and update without a page rebuild; a progress tick SHALL update only the affected row, never re-render the grid |


---

## 8. Constraints (measured or platform)

These are not preferences; they shape the design.

| id | constraint | source |
| -- | ---------- | ------ |
| C-1 | Native `web`/`video` views ignore geometry assigned after creation. | `KNOWN-ISSUES.md` §3 |
| C-2 | Taps on a native view never reach a Corona listener; a Corona chip on top of a native view is still *under* it. | §4, §5 |
| C-3 | `layer_web` / `layer_video` resolve local files against `system.ResourceDirectory` (hardcoded), so a downloaded file needs either a per-layer base-dir override or a view created by us. | `kwik/components/kwik/layer_web.lua:52-56`, `layer_video.lua:47,73` |
| C-4 | Kwik page files and `components/<page>/layers/*` are exporter output; the CLI reads a literal `layers = { … }` and breaks on expressions. | `KNOWN-ISSUES.md` §7 |
| C-5 | `onInit` runs before `UI.sceneGroup` exists; UI must be built in `didShow`, deferred one frame. | §8 |
| C-6 | `iap_badger` v18 calls `require("plugin.google.iap.billing.v2")` on Android, but Google requires Play Billing Library ≥ 7 since 2025-08-31. | `iap_badger.lua:1666-1680`; Google deprecation FAQ |
| C-7 | `crypto.digest` hashes a whole string only — no streaming/file API. | `lua_definitions/crypto.lua` |
| C-8 | `network.download` cannot resume — an interrupted file restarts at zero unless the client uses `network.request` with a `Range` header (that is what `R-58` does). | Solar2D network docs, `GET-value` of the resume spike |
| C-9 | `display.captureScreen` does not capture native views, so visual evidence must be OS-level screenshots. | `KNOWN-ISSUES.md` §10 |
| C-10 | A downloaded latest replaces the page content only on the next page build (no in-place reload). | `KNOWN-ISSUES.md` §9 |
| C-11 | The bundled baseline is 1.6 MB HTML + 33.7 MB MP4; the archive will be larger, so storage policy matters. | `assets/www`, `assets/videos` |
| C-12 | `controller/index.lua` builds a fresh props table and hands it to `App.new`; `UI.props` is that table, not `env.props`. Mutating `env.props` after bootstrap reaches no layer. | `kwik/controller/index.lua:27-40`, `Application.lua:321`, `scene.lua:27` |
| C-13 | `network.download` has **no Range/resume**; `params.timeout` defaults to 30 s and is an idle timeout; there is no size cap because the body streams to disk. | `lua_definitions/network.lua:41-51` |

---

## 9. Assumptions

* A-1 The journey HTML is **self-contained** (inline CSS/JS, `data:` images), so it renders from
  `file://` with no network. Verified for the shipped baseline (`<title>The first page stops
  being a promise</title>`, no external `<script src>`/`<link href>`).
* A-2 The MP4 is H.264 in an MP4 container and plays through `native.newVideo`; audio is optional
  (the journey clips are typically silent).
* A-3 Journeys are immutable once published; a correction is published as a new id.
* A-4 The publisher runs the existing journey-report pipeline; this feature only packages and
  serves its output.
* A-5 v1 ships on iOS plus the direct-download macOS/Windows builds and the web viewer; Android
  waits for the billing decision (`OQ-6`).
* A-6 The archive keeps growing: new journeys arrive often enough that a one-time unlock stays a
  fair trade. If publishing stops, the price (not the mechanism) is the thing to revisit.

---

## 10. Open questions / decisions needed before implementation

Recommendations are the default the design assumes; a "no" changes the design section named.

| id | question | recommendation | affects |
| -- | -------- | -------------- | ------- |
| OQ-1 | What product id and price? | Apple: `com.kwiksher.kwik5.journey.archive` (non-consumable), tier chosen at submission; Polar: one one-time product with the same price | `providers/`, paywall copy |
| OQ-2 | Receipt-gated media: when? | Token-gated media **from the first deployment** (`R-50`, fail closed). The remaining choice is only whether `/v1/entitlement` verifies a real Apple JWS before the closed beta (it must before launch); until then a dev-only mint script stands in | `DESIGN` §11.4, §13 |
| OQ-3 | Duplicate dates? | `YYYY-MM-DD`, `-2` suffix on collision, everything keyed by `id` | R-11, schema |
| OQ-4 | Is the latest also listed in the archive? | Yes, at the top, marked "Latest" | list UI |
| OQ-5 | Can a reader delete downloads? | Yes, per journey, with a confirm | R-12, UI |
| OQ-6 | Android release? | Blocked until a Billing-7-capable plugin/adapter exists | C-6, plan phase 8 |
| OQ-7 | Viewer as overlay or dedicated Kwik page? | Overlay (runtime-created native view), because geometry is fixed at create time anyway | DESIGN §8 |
| OQ-8 | Thumbnails: download eagerly or on demand? | Eagerly on catalog sync, small JPEG, best-effort; list works without them | R-29 |
| OQ-9 | API hostname: is a custom domain available, and who owns the DNS zone? | `journeys.kwiksher.com` for prod, `journeys.stage.kwiksher.com` for stage (custom domain → Worker, `AD-16`). If the zone is not ours to edit, fall back to `journey-api.<account>.workers.dev` — that changes `apiBase` and an allow-list, nothing else. An R2 public URL is never an option (`R-50`) | `DESIGN` §11.0, `custom/config/env/*.lua` |
| OQ-10 | Where does the index live relative to other app state? | `index.json` at Application Support **root** (as requested), journeys under `journeys/` | R-3, R-8 |
| OQ-11 | Which providers does v1 actually ship? | **Polar (web / macOS direct / Windows) + Apple (iOS)**; Google when Android ships. Polar is the MoR for direct builds only — not inside an App Store or Play listing | `DESIGN` §9.7 |
| OQ-12 | Take the iOS "reader app / US external link" route so Polar can be used there too? | No for v1: Apple IAP on iOS. The route exists (books/audio/video reader apps; US storefront links post-*Epic*) but it is an App Review negotiation, not a config flag | `DESIGN` §9.7, `RS-12` |
| OQ-13 | UI state layer: explicit `journey.on` + `list()`, or **nanostores** derived stores? | **decided: nanostores for the archive grid** (`DESIGN` §7.3) — the editor already feeds its tables this way, so it is proven in this lineage; the downloader and FSM keep explicit state. Conditions: vendor the copy + `setTimeout` shim, derived-init canary at boot, leak test per `RD-6` | `JOURNEY-STORE-OPTIONS.md` §1, `DESIGN` §7.3 |
| OQ-14 | Is there a guided multi-journey flow ("fetch everything", with consent/space/network branches)? | no flow in v1, therefore no BehaviorTree. Revisit only if that flow is asked for | `JOURNEY-STORE-OPTIONS.md` §2, `RD-7` |
| OQ-15 | Monetization model | **DECIDED 2026-12-01: single non-consumable unlock for v1** (`DESIGN` §9.8, `AD-15`) — covers all archived journeys and those published later, on every device; no ledger. Credits are out (`R-61`); per-journey products / season pass remain possible later behind `entitled(id)` | `DESIGN` §9.8 |

---

## 11. Definition of done (v1)

1. `US-1 … US-10` pass on the iOS Simulator with a real device build for US-3/US-4.
2. A buyer can: sync catalog → unlock → download → view HTML → view MP4 → close → rotate →
   reopen offline, on a fresh install, without restarting.
3. A non-buyer sees the paywall, can cancel, and remains locked; a previous buyer can restore; a
   refund (store-reported locally, or via `OQ-2`'s server path) relocks the archive while leaving
   already-downloaded files on disk.
4. Killing the app mid-download leaves `index.json` truthful and no playable partial file.
5. `index.json` and `app support/journeys/` match: every `complete` entry has all files; every
   folder has an entry.
6. The publisher uploads a new journey and it appears in the app after a refresh, with no build.
7. `Scripts/journey_publish.py --check` and the Worker tests pass in CI.
8. Evidence: OS-level screenshots of latest / archive locked / paywall / archive unlocked /
   downloading / downloaded / viewer HTML / viewer MP4, plus the log excerpt for one full
   download.
