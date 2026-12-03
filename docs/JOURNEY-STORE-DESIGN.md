# Journey Store — design specification

Status: draft v0.1 — 2026-12-01
Implements: [`JOURNEY-STORE-REQUIREMENTS.md`](JOURNEY-STORE-REQUIREMENTS.md)
Execution: [`JOURNEY-STORE-PLAN.md`](JOURNEY-STORE-PLAN.md)
Diagrams (Mermaid): [`JOURNEY-STORE-DIAGRAMS.md`](JOURNEY-STORE-DIAGRAMS.md) — module map,
deployment, boot, entitlement→token→download, both state machines, latest resolution, tap routing,
viewer lifecycle, failure classification. Tables remain authoritative where they overlap.

Requirement ids (`R-…`, `N-…`, `C-…`) are cited inline. Code in this document is **shaped, not
final**: it fixes names, ordering and data, which is what later phases must not re-litigate.

---

## 1. Shape of the system

```
   publisher (dev box / CI)                          Cloudflare
 ┌──────────────────────────┐        ┌────────────────────────────────────────┐
 │ Scripts/journey_publish  │        │ R2  journey-media                      │
 │  out/<date>/             │ upload │   catalog.json                         │
 │   journey.html           ├───────►│   journeys/<id>/meta.json              │
 │   journey.mp4            │        │   journeys/<id>/journey.html           │
 │   thumb.jpg              │        │   journeys/<id>/journey.mp4            │
 │  → meta.json             │        │   thumbs/<id>.jpg  (PUBLIC, R-54)      │
 │  → catalog.json          │        └──────────────▲─────────────────────────┘
 └──────────────────────────┘                       │ binding
                                        ┌───────────┴────────────┐
                                        │ Worker `journey-api`   │
                                        │  GET /v1/catalog       │
                                        │  GET /v1/journeys/…    │
                                        │  HEAD / Range / ETag   │
                                        └───────────▲────────────┘
                                                    │ HTTPS
 ┌──────────────────────────────────────────────────┴─────────────────────────┐
 │ Solar2D app (Kwik book `journey`)                                            │
 │                                                                              │
 │  main.lua ──► custom.journey.boot()          (index, store, config)         │
 │  latest.lua ─► custom.journey.layers.bind()  (per-layer base dir + file)    │
 │  archive.lua ─► custom component `journeyArchive` (list, paywall, download) │
 │                                                                              │
 │  custom/journey/{index,config,paths,index_json,remote,downloader,store,      │
 │                  layers,native_dir,archive,viewer,format}.lua                │
 │                                                                              │
 │  APP_SUPPORT/  index.json            (record of downloadables, R-3)          │
 │                journeys/<date>/     meta.json, journey.html, journey.mp4    │
 └──────────────────────────────────────────────────────────────────────────────┘
```

Three independent pieces, deliberately:

| piece | language | why separate |
| ----- | -------- | ------------ |
| client module | Lua (Solar2D) | must run inside the app, testable in the Simulator |
| REST API | TypeScript on Cloudflare Workers + R2 | no server to operate; content is static files with a thin manifest |
| publisher | Python, next to the existing `Scripts/` | the journey HTML/MP4 already come from a Python pipeline |

The **path layout is the contract** between them: what the publisher writes under
`journeys/<id>/` is exactly what the app downloads into `APP_SUPPORT/journeys/<id>/`, with the
same file names (`R-9`). That is why a plain static file server is a valid development backend.

---

## 2. Repository additions

```
Solar2D/custom/journey.lua                 façade: require("custom.journey")
Solar2D/custom/journey/
  config.lua          endpoints, product ids, limits, debug flags
  paths.lua           Application Support paths, mkdir, rename, exists, size
  index_json.lua      schema, load/save (atomic), reconcile, migration
  catalog.lua         catalog model: diff, merge, resolve latest, staleness
  remote.lua          HTTP: fetch catalog, download one file, retry/backoff
  downloader.lua      queue, per-journey state machine, progress events
  entitlement.lua     facade: entitled/purchase/restore/activate + provider selection
  providers/
    apple.lua         iap_badger (iOS / Mac App Store), receipts -> /v1/entitlement/apple
    google.lua        iap_badger + Billing-7 adapter (Android, gated)
    polar.lua         license key + activation (web / mac/win direct), -> /v1/entitlement/polar
  layers.lua          binds latest page layers to a resolved source
  native_dir.lua      patches layer_web/layer_video to honour a per-layer base dir
  stores.lua          nanostores: catalog, downloads, entitled, rows, progress (UI projection)
  vendor/nanostores/  vendored copy + setTimeout shim (lua_modules/ is gitignored, N-12)
  archive.lua         view-model for the archive list (no UI drawing)
  viewer.lua          runtime-created native web/video surface + control strip
  format.lua          date/title/bytes/percent/strings
  locale.lua          en/ja UI strings (N-7)

Solar2D/custom/components/
  journeyArchive.lua  Kwik custom component: draws the list, paywall, progress
  journeyLatest.lua   Kwik custom component: latest-page bind + "new journey" affordance

Scripts/journey_publish.py                package + catalog + upload
Server/journey-api/                       Cloudflare Worker (TS, wrangler, vitest)
fixtures/journeys/<date>/                tiny HTML + 2 s MP4 for tests (R-46)
```

No file under `Solar2D/App/` is edited except the two preludes that must run there
(`latest.lua`, and `archive.lua` if the exporter needs a layer). Everything else is registered
through `kwik.setCustomModule("custom", { components = { …, "journeyArchive", "journeyLatest" } })`
(`main.lua`), matching the existing `pageLayout` pattern and `C-4`.

---

## 3. Client storage layout

`APP_SUPPORT = system.pathForFile("", system.ApplicationSupportDirectory)`

Measured in the Simulator (Solar2D 3.0.0 build 2026.3736):

```
~/Library/Application Support/Corona Simulator/Solar2D-52B884FC5FD39F0931A9FDCAC6357E5F/Application Support/
  kwik_assets_journey.json              ← existing Kwik files, untouched
  kwik_asset_mtimes_journey.json
  index.json                            ← NEW, at the root (R-3)
  index.json.tmp                        ← transient, only during a save
  journeys/
    2026-12-01/
      meta.json
      journey.html
      journey.mp4
    2026-11-24/
      …
  thumbs/
    2026-12-01.jpg                       ← public art cache, token-free (R-54)
```

Rules:

* `journeys/<id>/` is named from `meta.date` (`R-8`, `R-11`); `id == date` unless a collision
  forced `<date>-2`. **All code keys by `id`**, only the folder name carries the date.
* File names inside a folder are fixed (`R-9`). The catalog still names a role→path so the server
  can move to a new layout later without a client change; the client only cares about the
  *role* and writes it under the fixed local name.
* Writes are staged elsewhere: `system.TemporaryDirectory/journey-<id>-<role>.part`, then
  `os.rename` into the journey folder (same volume, atomic on iOS/Android/macOS). `R-10`.
* The bundle (`system.ResourceDirectory`) is read-only; the latest override never touches it
  (`R-21`).

#### Which directory, and why (`R-62`)

Four writable places exist in Solar2D and only one of them is right for paid content:

| directory | purgeable by the OS | backed up (iOS) | used for |
| --------- | ------------------- | --------------- | -------- |
| `system.ResourceDirectory` | no (read-only) | n/a — in the bundle | the bundled baseline only (`R-21`) |
| **`system.ApplicationSupportDirectory`** | **no** | **yes** | **the durable copy of everything downloaded** — `journeys/<id>/`, `index.json`, `thumbs/`, `journey_store.txt` |
| `system.CachesDirectory` | **yes, any time** | no | only reconstructible intermediates: `RD-9b`'s decrypted playback copy, `RD-1`'s re-fetchable large artifacts |
| `system.TemporaryDirectory` | yes | no | staging a download before its atomic rename (`R-10`) |

The rule that follows, and the answer to "do we keep it so we do not download again":

* **the downloaded bytes are durable and stay durable** — a `complete` entry lives in Application
  Support until the *user* deletes it (`R-12`) or it is found corrupt. A purgeable cache is never
  the home of something the user paid to fetch; "it vanished, download it again" is a bug from the
  reader's point of view, and on cellular it is a data charge we caused.
* **only a derivable copy may live in Caches** — the transient plaintext of `RD-9b`, or a large
  artifact that is explicitly re-fetchable (`RD-1`). Both are recreated on demand and neither is
  recorded as `complete`.
* **never `system.DocumentsDirectory`** — on iOS that is visible in the Files app; paying content
  must not appear there.

With `RD-9b` the same journey therefore occupies two places at different times: the ciphertext in
`journeys/<id>/` (durable, counted against `N-4`) and a decrypted copy in `CachesDirectory` that
exists only while it plays (≈ +34 MB transiently, deleted on close and swept on boot). The
storage budget must be read as "durable bytes", not "peak bytes".

Storage footprint (v1): baseline 35 MB in the bundle, downloads ≤ 500 MB durable (`N-4`). Delete
removes the journey folder plus the index entry (`R-12`), and the cache copy if one is open.

**Prior art.** Kwik 4 (`kwik4tmplt/components/store/downloadManagerV2.lua:290-355`) unpacks a
downloaded book as `ApplicationSupport/<book><version>/{images,videos,sprites,particles,WWW,
thumbnails}/…` — the *same inner layout as the bundle* — and the reader then flips `systemDir`
to ApplicationSupport together with every `*Dir` prefix (`components/store/UI.lua:82-131`).
`journeys/<id>/` is the same idea with the date as the folder key and a flat, fixed file set
(AD-3); nothing there is re-derived from the bundle's `assets/*` tree, because a journey has no
images, sprites or audio of its own — it is one HTML and one MP4.

---

## 4. Data contracts

### 4.1 `meta.json` — one per journey, authored/generated at publish time

```json
{
  "schemaVersion": 1,
  "id": "2026-12-01",
  "date": "2026-12-01",
  "title": "The first page stops being a promise",
  "subtitle": "Cloud sandbox, week 1",
  "description": "From a render on this Mac to a deployed worker: what it took to serve one real page from the cloud.",
  "language": "en",
  "publishedAt": "2026-12-01T07:41:00Z",
  "language": "en",
  "durationSec": 93,
  "free": false,
  "tags": ["cloud", "sandbox"],
  "files": {
    "html":  { "bytes": 1687067, "sha256": "…" },
    "mp4":   { "bytes": 33745669, "sha256": "…" },
    "thumb": { "bytes": 24123, "sha256": "…" }
  }
}
```

`id` is the folder name (`R-8`) and the key everything uses; it equals `date` unless a collision
forced `<date>-2` (`R-11`). `title` defaults to the HTML `<title>` if the publisher is not given
one. `language` is an ISO 639-1 code and belongs to the **journey**, not the series: a set may have some
journeys translated and others not, so a missing language is simply absent, never mislabelled. Two
language variants of one journey are two entries; until ids are language-aware (#5/#6) the second one
carries a numeric suffix. `description` is one or two sentences for the buyer, shown under the title on the latest page;
it is optional, the publisher takes `--description` or a `description.txt` beside the sources, and
the app hides the block when it is empty — an empty string and an absent field mean the same thing. `free` defaults to `false`; the entry the catalog marks `latest` is free by definition
(`US-1`). `html` is the only mandatory role besides `meta`; `mp4` and `thumb` may be absent
(`R-9`), and a `meta.json` copied to disk is *evidence*, not authority — see the precedence rule
below.

### 4.2 `catalog.json` — server manifest, the only thing the app fetches to learn what exists

Schema **v2** (issue #5): journeys live inside `sets[]`, one fetch and one ETag for every series.

```json
{
  "schemaVersion": 2,
  "generatedAt": "2026-12-03T08:02:11Z",
  "baseUrl": "https://journeys.kwiksher.com/v1",
  "langs": ["en", "ja"],
  "sets": [
    {
      "id": "cloud",
      "abbr": "CS",
      "title": "Cloud sandbox",
      "latest": "2026-12-01",
      "journeys": [
        {
          "id": "2026-12-01",
          "date": "2026-12-01",
          "title": "The first page stops being a promise",
          "subtitle": "Cloud sandbox, week 1",
          "language": "en",
          "publishedAt": "2026-12-01T07:41:00Z",
          "durationSec": 93,
          "free": true,
          "files": {
            "meta":  { "path": "journeys/cloud/en/2026-12-01/meta.json",   "bytes": 512,     "sha256": "…" },
            "html":  { "path": "journeys/cloud/en/2026-12-01/journey.html", "bytes": 1687067, "sha256": "…" },
            "mp4":   { "path": "journeys/cloud/en/2026-12-01/journey.mp4",  "bytes": 33745669,"sha256": "…" },
            "thumb": { "path": "thumbs/cloud/en/2026-12-01.jpg",            "bytes": 24123,   "sha256": "…" }
          }
        }
      ]
    }
  ]
}
```

* `abbr` is **authored** (1–4 uppercase letters/digits) and unique across sets; `title` is the line
  the archive prints under the bar. `latest` is **per set** and must exist in that set and be free
  (US-1 stays per set); a newer journey in the set becomes its latest, publishing an older language
  twin of an existing one does not.
* `langs` is **derived** (every `language` in the tree), so the client can build its dropdown before
  downloading anything. `language` is on the journey, never on the set (a series is partly translated).
* Storage paths carry the set and the language (`journeys/<set>/<lang>/<id>/…`,
  `thumbs/<set>/<lang>/<id>.jpg`), so the same date can exist in two languages and one date may not
  appear in two sets (`--check` rejects both a duplicate abbreviation and a cross-set id collision).
* Sorted by `date` descending **within each set**; `path` is bucket-relative and immutable. Media
  never overwrites a path; a correction is a new `id` (`A-3`).
* `bytes` and `sha256` are mandatory for every role that is present; `mp4` and `thumb` may be
  absent (`R-9`).
* `thumb` lives under `thumbs/`, **outside** `journeys/` — shop-window content, served without a
  token (`R-54`, §11.4). Everything under `journeys/` is paid media.
* A catalog whose `schemaVersion` is newer than the client understands is still listed, unknown
  fields and roles are ignored, and nothing is downloaded from it (`R-56`). The client accepts v1
  (flat `latest` + `journeys`) and presents it as one anonymous set, so an install from before the
  split keeps working.
* The catalog is authoritative for *listing*: an entry it no longer mentions is hidden, its files
  stay on disk, and it is never auto-downloaded again (`R-55`).

**Client keys.** The catalog keeps the human date `id`; everything local is keyed by
`<set>__<language>__<id>` (`catalog.key`), which is also the folder name under `journeys/` and the
thumbnail name, so `index.json → downloads`, `journeys/<id>/` and `thumbs/<id>.jpg` can never collide
across sets or languages. Per-device set state lives in `index.json → ui.sets = { selected, shown,
order }`; `ui.lang` is the language being read.

**Precedence.** For bytes, hashes and URLs, `catalog.json` is the single source of truth; a
journey's own `meta.json` is used only to (a) adopt an orphaned folder during the boot reconcile
and (b) let a human read what a folder is. When the two disagree, the catalog wins and the entry
is marked `stale`.

### 4.3 `index.json` — client record, Application Support root

```json
{
  "schemaVersion": 1,
  "app": { "book": "journey", "bundle": "com.kwiksher.kwik5.journey" },
  "entitlement": {
    "product": "journey_archive",
    "provider": "apple",              // apple | google | polar | fixture
    "active": true,
    "state": "GRANTED",              // provider state (R-52); "GRANTED" for store providers
    "activationId": null,            // polar only — never the license key (R-53)
    "updatedAt": "2026-12-01T09:10:02Z"
  },
  "catalog": {
    "etag": "W/\"8f3c…\"",
    "fetchedAt": "2026-12-01T09:11:40Z",
    "latest": "2026-12-01",
    "baseUrl": "https://journeys.kwiksher.com/v1",
    "journeys": [ … verbatim catalog entries … ]
  },
  "downloads": {
    "2026-12-01": {
      "id": "2026-12-01",
      "date": "2026-12-01",
      "title": "The first page stops being a promise",
      "status": "complete",
      "source": "remote",
      "files": {
        "meta":  { "name": "meta.json",    "bytes": 512,     "sha256": "…", "verified": true },
        "html":  { "name": "journey.html", "bytes": 1687067, "sha256": "…", "verified": true },
        "mp4":   { "name": "journey.mp4",  "bytes": 33745669,"sha256": "…", "verified": false }
      },
      "downloadedAt": "2026-12-01T09:14:55Z",
      "lastError": null
    }
  },
  "thumbs": {
    "2026-12-01": { "name": "2026-12-01.jpg", "bytes": 24123, "sha256": "…",
                    "fetchedAt": "2026-12-01T09:11:41Z" }
  },
  "ui": { "lastOpened": "2026-11-24", "lastKind": "html" }
}
```

* One file, two concerns: `catalog` is a cache (disposable), `downloads` is the record
  (`R-3`). Losing `catalog` is harmless; losing `downloads` is recovered by the reconcile scan
  (`R-5`).
* `status ∈ {pending, downloading, partial, complete, failed, stale}`. `complete` requires every
  mandatory role present with matching `bytes` (`R-14`).
* `thumbs` is a separate, **public** cache (`R-54`): fetched best-effort on catalog sync for every
  entry, locked ones included, stored at `APP_SUPPORT/thumbs/<id>.jpg`. It is never inside a journey
  folder, never part of `status`, and losing it costs only the artwork — the card falls back to a
  date block (`R-29`).
* `verified` is per file: `true` = size checked **and** sha256 checked; `false` = size only
  (`N-2`; see §10.3 for why the MP4 may be size-only).
* Unknown `schemaVersion` → read-only mode: the app still lists and opens what it can, refuses
  to download, and logs `[journey] index schema=2 unsupported` (`R-7`).

### 4.4 JSON handling

`json` is available (Kwik/bookstore already uses `json.decode`). Rules:

* Never `json.decode` untrusted bytes without `pcall`.
* Numbers arriving as floats (`bytes` > 2^31 is fine in Lua 5.1 doubles) are compared with a
  1-byte tolerance? **No** — exact equality; Solar2D reports byte counts exactly.
* Keys are written in a deterministic order by a hand-rolled writer? **No** — use `json.encode`;
  the file is a record, not a diff base. Human readability is preserved with
  `json.encode(index)` and a two-space indent only if the encoder supports it (Kwik's does not
  reliably), so the file is compact and `jq` in support means piping through a formatter.

---

## 5. Client module: façade and internals

### 5.1 Public API (`custom/journey.lua`)

```lua
local journey = require("custom.journey")

-- lifecycle
journey.boot(opts)        -- opts = { book=, page=, debug= } — idempotent, called from main.lua
journey.ready()           -- true once the index is loaded (or rebuilt)
journey.shutdown()        -- flush index, cancel timers (tests)

-- entitlement
journey.provider()                 -- "apple" | "google" | "polar" (§9.7)
journey.entitled()                 -- boolean, cached; the only gate the UI reads
journey.entitlementState()         -- GRANTED | OFFLINE_GRACE | NO_NETWORK | EXPIRED |
                                   -- REVOKED | USAGE_EXCEEDED | SERVER_ERROR   (R-52)
journey.price()                    -- localized string or nil (store may not have answered)
journey.purchase(opts)             -- opts = { onSuccess, onCancel, onFail }   (apple/google)
journey.restore(opts)              -- same callbacks                        (apple/google)
journey.activate(key, opts)        -- polar: license key -> activation -> token
journey.deactivate(opts)           -- polar: free this install's activation slot
journey.debugSetEntitled(bool)     -- development only (R-45)

-- catalog + entries
journey.sync(opts)                 -- opts = { onDone(ok, changed), onFail(err) }
journey.refresh()                  -- fire-and-forget sync
journey.list()                     -- ordered array of view entries (see §7.2)
journey.entry(id)
journey.latest()                   -- { id, kind="downloaded"|"embedded", html, mp4, title, date }

-- download
journey.download(id, opts)         -- opts = { onProgress, onDone, onFail }
journey.cancel()
journey.queueLength()
journey.delete(id)

-- viewer
journey.open(id, kind)             -- kind = "html" | "video"; nil closes whatever is open
journey.close()

-- events (single listener per name, last wins — keep it simple)
journey.on("entitlement"|"catalog"|"download"|"index", fn)
```

`boot` never blocks on the network and never shows UI. It is safe to call before
`kwik.bootstrap` because it touches only the filesystem and `iap_badger`.

### 5.2 Module responsibilities

| file | owns | may not |
| ---- | ---- | ------- |
| `config.lua` | constants, `apiBase` per environment, product ids, limits, `simulatorPrice` | read files |
| `paths.lua` | `APP_SUPPORT`, `journeys/<id>/…`, mkdir/rename/exists/size, temp names | interpret JSON |
| `index_json.lua` | load/save/atomic write/reconcile/quarantine | network |
| `catalog.lua` | merge server catalog into index, diff, resolve latest, staleness | IO |
| `remote.lua` | `network.download` wrapper, retry/backoff, status/bytes checks, progress | know about journeys |
| `downloader.lua` | queue, state machine, staging, digest, commit, index updates | draw |
| `entitlement.lua` | provider selection by `targetAppStore`, the single `entitled()` answer, purchase/restore/activate routing, index cache | download |
| `providers/*` | one store per file: `iap_badger` (apple), Billing adapter (google), Polar license keys (polar) | each other's state, UI |
| `layers.lua` | resolve latest source, rewrite the two layer `properties` | create views |
| `native_dir.lua` | wrap `layer_web.create` / `layer_video.create` for a per-layer base dir | anything else |
| `stores.lua` | the UI projection: four stores + a derived `rows`, created once at boot | IO, transitions, drawing |
| `archive.lua` | build the view-model rows, filter/sort, copy strings | draw |
| `viewer.lua` | create/destroy native web/video full-screen, control strip, rotation | own the list |
| `format.lua` / `locale.lua` | strings, dates, bytes, percent | IO |

The UI components (`custom/components/journeyArchive.lua`, `journeyLatest.lua`) are the only
places that call `display.*`/`widget.*`; they consume `journey.list()` and the events.

### 5.3 Boot sequence

```lua
-- Solar2D/main.lua, between `require("kwiksher.kwik")` and `kwik.bootstrap(env.props)`
local journey = require("custom.journey")
journey.boot{ book = env.book, page = env.page, debug = (env.mode ~= "production") }
```

`boot` must run after the plugin is required (so `components.kwik.*` and `kwikGlobal.ROOT`
resolve) and before bootstrap, because it installs the layer-class patch of §6.2 when
`sourceMode == "layers"` (the default).

`boot` must not try to reach the layer classes through `env.props`: `controller/index.lua`
builds a **fresh** props table (`systemDir = system.ResourceDirectory`, `assetDir =
"App/<book>/assets/"`, …) and hands *that* table to `App.new`, which stores it as `app.props`;
`controller/scene.lua` then assigns the same table to `UI.props`. Mutating `env.props` after
bootstrap therefore changes nothing that a layer can see. The mutable table is
`require("controller.Application").get().props` — the Kwik 5 equivalent of Kwik 4's `_K`
(`C-12`, §6.3).

```
main.lua
 └─ journey.boot{ book=env.book, page=env.page }
     1. paths.ensure()          mkdir journeys/
     2. index_json.load()       pcall decode; on error → quarantine + rebuild from folders
     3. reconcile()             adopt folders, demote missing files            (R-5)
     4. entitlement.init()     select provider; iap_badger init (once) or load the
                               Polar activation; entitlement from store/inventory
     5. downloader.resume()     any entry left "downloading" → "pending"        (US-9)
     6. sync() in a timer(0)    conditional GET /v1/catalog                      (R-2)
```

Nothing here may fail the app: each step is `pcall`-guarded and reports through the
`[journey]` log line (`R-19`).

### 5.4 Event + index write discipline

* One writer: every mutation goes through `index_json.save()`, which serialises through a
  single pending-save flag (a second save while one is in flight sets `dirty` and runs after).
* Saves are throttled to ≤ 1 per 250 ms during a download, and forced on state transitions
  (`complete`, `failed`, `entitlement`).
* `save()` writes `index.json.tmp`, `os.rename` to `index.json`, deletes the temp on failure.
* Listeners are called outside the write path, in a `timer.performWithDelay(0, …)`, so a listener
  that saves again cannot recurse.

A reactive alternative (nanostores derived stores) is evaluated in
[`JOURNEY-STORE-OPTIONS.md`](JOURNEY-STORE-OPTIONS.md) §1 and is **not** a v1 dependency; the
explicit listener/`list()` pair above is what the gates test.

---

## 6. Latest page binding

### 6.1 Why a patch is needed

`layer_web` and `layer_video` hardcode the resource directory (`C-3`):

```lua
-- layer_web.lua
obj:request(UI.props.wwwDir .. props.url, UI.props.systemDir)   -- systemDir = system.ResourceDirectory
-- layer_video.lua
obj:load(UI.props.assetDir .. props.url, UI.props.systemDir)     -- same
```

`UI.props` is the shared app props table, so mutating `UI.props.systemDir` globally would break
every other layer (images resolve through `imgDir`, sprites through `spriteDir`). The override
must be **per layer, per create**.

### 6.2 `native_dir.lua` — install once, before any layer class is captured

This is the default (`config.sourceMode = "layers"`): only the two replacement layers are
pointed at Application Support, every other layer class keeps the app props it was given.
§6.3 is the Kwik 4-shaped alternative (`"page"`), kept because it is the mechanism this
codebase's ancestor actually shipped.

```lua
local M = { installed = false }

function M.install()
  if M.installed then return end
  M.installed = true

  local function wrap(pathMod, dirKey)
    local class = require(pathMod)          -- components.kwik.layer_web / layer_video
    local create = class.create
    class.create = function(self, UI)
      local p = self.properties or {}
      local base, prefix = p.baseDir, p.dirPrefix
      if not base then return create(self, UI) end
      local savedBase, savedDir = UI.props.systemDir, UI.props[dirKey]
      UI.props.systemDir, UI.props[dirKey] = base, prefix or ""
      local ok, err = pcall(create, self, UI)
      UI.props.systemDir, UI.props[dirKey] = savedBase, savedDir
      if not ok then error(err) end
    end
  end

  wrap("components.kwik.layer_web",   "wwwDir")
  wrap("components.kwik.layer_video", "assetDir")
end
```

**Ordering is load-bearing** (this is exactly the trap `custom/components/pageLayout.lua`
documents for `fullscreen.publish`):

1. `install()` runs from `journey.boot()` in `main.lua` — after `require("kwiksher.kwik")` (so
   `components.kwik.*` resolves and `kwikGlobal.ROOT` is set) and before `kwik.bootstrap`.
2. `fullscreen.publish(...)` runs in the **page prelude** and captures `mod.create`, which now
   resolves through the instance's metatable to the wrapped base function.
3. `layers.bind(...)` (below) sets data on the instance modules; it does not wrap, so it may run
   before or after `fullscreen.publish`.

`install()` requires only the **base class** modules (`components.kwik.layer_web` /
`layer_video`). It must never require a page's instance module (`App.<book>.components.<page>
.layers.<name>_<class>`) that early: those call `newModule(...)` at load, which is the
"loop or previous error loading module" failure `pageLayout.lua` warns about. If early
requiring of the base classes ever misbehaves instead, the fallback is to move `install()` to
the first line of `layers.bind()` — which then must be called before `fullscreen.publish()` in
the page prelude.

### 6.3 Page mode — the Kwik 4 `setDir` switch (`config.sourceMode = "page"`)

Kwik 4 solved the same problem globally: `_K.systemDir` plus the asset-dir prefixes are one
mutable set, flipped per page transition. The mechanism, verbatim from `kwik4tmplt`:

| piece | file | what it does |
| ----- | ---- | ------------ |
| the switch | `components/store/UI.lua:79-131` | `setSystemDir[type.pages \| tmplt]`: `if downloadManager.hasDownloaded(ep)` → `systemDir = ApplicationSupport`, `imgDir/audioDir/videoDir/… = <book>/<kind>/`; else Resource + `assets/<kind>/` |
| the trigger | `components/store/UI.lua:133-166`, `components/pageXXX/page_swipe.lua:108`, `…/page_swipe_curl.lua:91,121,236` | `ui.setDir(nextPage)` is called immediately **before** `composer.gotoScene`, i.e. before the page builds |
| the fallback | `components/store/model.lua:133-142` | `composer.gotoScene` is overridden to flip the same dirs per target scene |
| nothing restores it | — | the next `setDir` fixes it; a page that never calls it inherits the last value |

Kwik 5 still carries the stub this table expects: `components/bookstore/controller/pageCommand.lua:73`
defines `M.setDir(pageNum)` and **nothing in the plugin ever calls it** — the caller was the
Kwik 4 store FSM. So page mode calls its own `setDir` from the page prelude; waiting for the
plugin hook is waiting for a function that is never invoked.

Adapted to Kwik 5, that is a page-scoped mutation of the shared props table, performed in the
page prelude (the same slot where `fullscreen.publish` runs, before `controller.scene.new`):

```lua
function M.setDir(app, src)                -- app = require("controller.Application").get()
  local props = app.props                  -- NOT env.props (see §5.3, C-12)
  if src.kind ~= "downloaded" then return end
  M.saved = { systemDir = props.systemDir, wwwDir = props.wwwDir, assetDir = props.assetDir,
              imgDir = props.imgDir, spriteDir = props.spriteDir, audioDir = props.audioDir,
              particleDir = props.particleDir, thumbDir = props.thumbDir }
  props.systemDir = system.ApplicationSupportDirectory
  props.wwwDir    = "journeys/" .. src.id .. "/"
  props.assetDir  = "journeys/" .. src.id .. "/"
end

function M.unsetDir(app)                   -- called from the page's first didShow
  for k, v in pairs(M.saved or {}) do app.props[k] = v end
  M.saved = nil
end
```

Why it is **not** the default:

* It is all-or-nothing. `UI.props` feeds **every** layer class: `imgDir` (`layer_image`,
  `layer_mask`, `layer_filter`), `spriteDir`, `audioDir`, `particleDir`, `thumbDir`, plus
  `wwwDir`/`assetDir`. A page built with `systemDir = ApplicationSupport` cannot load a single
  bundled image. That is fine today **only** because the `latest` page's non-native layers are a
  procedural `bg` (`display.newRect`); the moment a poster or a logo is added to that page, page
  mode blanks it.
* It is a global that must be put back. Kwik 4 could get away with never restoring (its next
  `setDir` always ran first); in Kwik 5 a wrong `systemDir` is silent — the image just does not
  draw — so the restore is mandatory (`R-49`), and its only reliable trigger is `didShow` of the
  page that flipped it.
* It does not remove the need for `layers.bind`: the layer's own `url` still has to become
  `journey.html` / `journey.mp4`; page mode only moves *where* the prefix comes from.

Both modes therefore share `layers.source()` and `layers.bind()`; only the prefix mechanism
differs, and `config.sourceMode` selects it. S-0.3 (plan) compares them on the Simulator and the
result is recorded in `KNOWN-ISSUES`, so the choice is measured, not inherited.

### 6.4 `layers.lua` — resolve and bind

```lua
function M.source()                     -- resolution order, R-20
  local idx = index_json.current()
  -- 1. catalog latest, if complete on disk
  -- 2. else the newest complete download (so a deleted latest does not look like a downgrade)
  -- 3. else the embedded baseline
  local id = catalog.latestId(idx)
  local e  = id and idx.downloads[id]
  if not (e and e.status == "complete") then
    local fallback = catalog.newestComplete(idx)
    e = fallback and idx.downloads[fallback] or nil
    id = fallback
  end
  if e and e.status == "complete" then
    return { kind = "downloaded", id = id, date = e.date, title = e.title,
             baseDir = system.ApplicationSupportDirectory,
             dirPrefix = "journeys/" .. id .. "/",
             html = "journey.html", mp4 = "journey.mp4" }
  end
  local env = require("env")
  return { kind = "embedded", id = nil,
           baseDir = nil,
           dirPrefix = "App/" .. env.book .. "/assets/www/",   -- not used; props default
           html = nil, mp4 = nil }
end

function M.bind(book, page)            -- called from the page prelude
  local src = M.source()
  local web   = require("App."..book..".components."..page..".layers.web_placeholder_web")
  local video = require("App."..book..".components."..page..".layers.video_placeholder_video")
  if src.kind == "downloaded" then
    web.properties.isLocal,   web.properties.url   = true, src.html
    web.properties.baseDir,   web.properties.dirPrefix = src.baseDir, src.dirPrefix
    video.properties.isLocal, video.properties.url = true, src.mp4
    video.properties.baseDir, video.properties.dirPrefix = src.baseDir, src.dirPrefix
  end
  print("[journey] latest source="..src.kind.." id="..tostring(src.id))   -- R-47
end
```

With `baseDir = system.ApplicationSupportDirectory`, `dirPrefix = "journeys/2026-12-01/"`:

```
web  : request("journeys/2026-12-01/" .. "journey.html", ApplicationSupportDirectory)
video: load   ("journeys/2026-12-01/" .. "journey.mp4",  ApplicationSupportDirectory)
```

`layer_video`'s existence check (`util.isFile(system.pathForFile(assetDir..url, systemDir))`)
resolves correctly under the override too, so a missing file prints its usual `ERROR: video file
not found` and the page degrades to the plate instead of crashing.

When `kind == "embedded"`, no property is touched: the exporter's own
`url = "videos/journey-cloud-sandbox.mp4"` / `url = "journey-cloud-sandbox.html"` and the app
props survive untouched, which is the current, working behaviour.

**Switch timing** (`C-10`): after a download completes, the page is rebuilt by the next page
transition (archive → latest). The UI says so ("Ready — open Latest"), never pretends the
current page swapped.

---

## 7. Archive page

### 7.0 Reaching the archive

`main.lua` sets `env.page = "latest"`, and nothing currently links the two pages. The
`journeyLatest` component adds a single `ARCHIVE` chip to the latest page, placed in the same
free zone the `FULL` chips use (`pageLayout` already computes slot rects; the chip goes at the
bottom-left of the page frame, clear of both native slots). On tap:

```lua
-- commands.kwik.pageAction is on package.path via kwik.lua's `folders` ("commands")
require("commands.kwik.pageAction"):gotoPage("archive", "slideLeft")
```

Verify the call form on the Simulator (the module is `M:gotoPage(pageName, effect, delay,
duration)`); if it misbehaves, `UI.scene.app` exposes the page machinery the generated page
commands use, and the chip can call that instead. The archive's own header carries a `LATEST`
chip back — the app always has both directions, so a locked reader is never trapped in the
archive.

### 7.1 Where the UI lives

`Solar2D/App/journey/archive.lua` is exporter output and keeps its literal
`layers = { { bg = {} } }` (`C-4`). The whole list is drawn by
`custom/components/journeyArchive.lua`, registered in `main.lua`:

```lua
kwik.setCustomModule("custom", {
  components = { "myComponent", "pageLayout", "journeyArchive", "journeyLatest", … }
})
```

The component builds in `didShow` (after `sceneGroup` exists, `C-5`), deferred one frame, and
tears down in `didHide`/`destroy`. It registers a single `journey.on("download")` listener and
removes it on hide — the classic double-listener bug in a Kwik page switch.

### 7.2 View model (pure, testable)

```lua
-- journey.list() → rows, newest first
{ id = "2026-12-01", date = "2026-12-01", title = "…", subtitle = "…",
  latest = true, free = true,
  state = "locked"|"available"|"queued"|"downloading"|"failed"|"complete"|"stale",
  progress = 0..1, bytes = 33745669, downloadedBytes = 0,
  thumbPath = "thumbs/2026-12-01.jpg" | nil,     -- public cache, not the paid bundle (R-54)
  error = nil | "network" | "space" | "corrupt" | "unavailable" }
```

This derivation is pure and recomputed on every event, which is the whole reason it exists: it can
be unit-tested without the Simulator (`N-10`), and it is the piece a reactive store would replace if
`OQ-13` ever flips (`JOURNEY-STORE-OPTIONS.md` §1).

Derivation: catalog order + `downloads[id].status` + entitlement. A row is `locked` when
`not entitled and not free`; `latest` is always free (`US-1`). `stale` when `complete` but the
catalog's `bytes`/`sha256` differ.

### 7.3 Layout

Adaptive in content units (`N-8`, `R-25`), never from the 1920×1280 design grid:

```
┌──────────────────────────────────────────────────────────┐
│ JOURNEY ARCHIVE            [↻] [RESTORE]        [← LATEST]│  header, 32 px
├──────────────────────────────────────────────────────────┤
│ ┌────────────┐ ┌────────────┐ ┌────────────┐             │  grid
│ │ thumb 16:9 │ │ thumb      │ │ thumb      │             │  card = w × (w*9/16 + 44)
│ │ 2026-12-01 │ │ 2026-11-24 │ │ 2026-11-17 │             │
│ │ Title …    │ │ Title …    │ │ 🔒 Title   │             │
│ │ [ LATEST ] │ │ [ GET 34M] │ │ [ UNLOCK ] │             │
│ └────────────┘ └────────────┘ └────────────┘             │
│                                                            │
│                     (scrollView)                           │
├──────────────────────────────────────────────────────────┤
│ 12 journeys · 96 MB on device               [UNLOCK $x.xx]│  footer when locked
└──────────────────────────────────────────────────────────┘
```

* Columns: `max(2, floor(availW / 170))`; card width from the column count, so portrait gets 2
  and landscape 4–5 with no hardcoded geometry.
* Header/footer are fixed; only the middle is a `widget.newScrollView`.
* Every interactive target ≥ 44×44 px; the state is icon **and** text (`N-8`).
* One `didShow` → build once; on rotation, rebuild the grid (cheap: ≤ 50 rows) instead of
  repositioning.

#### The grid is a subscriber, not a builder

The Kwik editor already solves this exact problem with nanostores: stores are created once
(`kwik/editor/index.lua:103-116` — `bookStore`, `pageStore`, `layerStore`, …), the table widget
listens (`kwik/editor/group/groupTable.lua:197`), and producers call `:set` from controllers
(`kwik/editor/group/controller/add.lua:49`). The table's listener destroys its rows and re-renders
from the new value:

```lua
UI.editor.groupStore:listen(function(_, value)
  self:destroy(); self.objs = {}
  if value and value.value then self.objs = self:render(value.value, …) end
end)
```

Same shape here, with one deliberate difference — **two store granularities**, because our data
changes at two very different rates:

| store (`N-15`: one source, no page rebuild) | holds | changes when | subscriber action |
| ----- | ----- | ------------ | ----------------- |
| `rows$` (derived from `catalog$`, `downloads$`, `entitled$`) | the array from §7.2 | a lifecycle transition (available→downloading→complete, entitlement, catalog sync) | destroy + re-render the grid (the editor's pattern) |
| `progress$` (`createMap`, keyed by journey id) | `0..1` for the entry in flight | 10× a second while downloading | move **one** card's bar and label in place; no re-render |

That split is the whole point: the editor can afford "re-render everything on every change"
because its data changes on user actions; a download progress tick at 10 Hz would rebuild 50
thumbnail groups forever. `rows$` never carries progress.

```lua
-- custom/journey/stores.lua — created once at boot, like editor/index.lua:103
local ns = require("nanostores.index")          -- vendored, see below
M.catalog   = ns.createStore()
M.downloads = ns.createStore()                  -- whole map; lifecycle only
M.entitled  = ns.createStore()
M.progress  = ns.createMap()                    -- per-id bars
M.rows      = ns.createDerived({M.catalog, M.downloads, M.entitled}, archive.rows)
```

Lifecycle, and the one runtime trap it hides:

```lua
function M:didShow(UI)
  M.live = UI                                  -- render target
  if not M.bound then
    M.bound = true
    M.unbindRows = stores.rows:listen(function(_, rows) if M.live then M:render(rows) end end)
    -- createMap listeners get (map, wholeTable, changedKey) — not (key, value)
    M.unbindProg = stores.progress:listen(function(_, mapValue, id)
      if M.live and id then M:setProgress(id, mapValue[id]) end
    end)
  end
end
```

Listening **once** and gating on `M.live` is copied from the editor on purpose — but it is *not*
enough to avoid the runtime trap, and the trap is bigger than a leak:

```lua
-- nanostores/lib/get-value.lua
function getValue(store)
  if store.active then return store.value end
  local unbind = store:subscribe(...)   -- activates a listener…
  unbind(_G)                            -- …then unsubscribes, which schedules setTimeout
  return result
end
```

`createDerived` calls exactly this on every source before it registers its own listeners, so the
**first** recompute of `rows$` reaches the teardown path with an inactive source. That path calls a
global `setTimeout` which this runtime does not define (`JOURNEY-STORE-OPTIONS.md` §1) —
`attempt to call a nil value`. So the shim is mandatory, not defensive:

* `custom/journey/vendor/nanostores/` carries `settimeout.lua` (`timer.performWithDelay`), loaded
  before any store is created, and `boot()` asserts `nanostores.getValue` works on a fresh store —
  a one-line canary that fails loudly instead of on the first page switch;
* the archive still listens once and clears `M.live` on `didHide`, because unsubscribing per visit
  would rebuild the derived chain every time for no gain;
* tests cover both paths (derived init, explicit `unbind`) since both are real.

Vendoring is also required for a different reason: `Solar2D/lua_modules/` is gitignored, so
`require("nanostores.index")` resolves only because the template installer put it there. The copy
under `custom/journey/vendor/` (MIT, ~440 lines without the TS bundle) is what the app depends on,
and `boot()` asserts it loaded before the first store is created (`N-12`).

Scroll position survives a re-render by capturing `scrollView.getContentPosition()` first and
restoring it after; a full re-render that resets the list to the top on every download
transition is a bug, not a preference (`US-5`).

### 7.4 States and affordances

| row state | badge | tap does |
| --------- | ----- | -------- |
| `locked` | 🔒 LOCKED | paywall |
| `available` | ↓ GET · 34 MB | start download (confirm if > 20 MB) |
| `queued` | … QUEUED | nothing (toast "one at a time") |
| `downloading` | 42 % + bar | cancel (confirm) |
| `failed` | ⚠ RETRY | retry that journey |
| `complete` | ▶ PLAY | open viewer (HTML) |
| `stale` | ⟳ UPDATE | re-download, keeps the old files playable until commit |

Long-press on `complete`/`stale` → Delete (`R-12`, `OQ-5`).

### 7.5 Paywall

A modal group inside the scene (not `native.showAlert`, because price/copy and a Restore link
are needed):

* title, one-paragraph copy, price button (`journey.price()`, fallback "Unlock archive"),
  Restore link, Close.
* `journey.purchase{ onSuccess = close + toast, onCancel = close quietly,
  onFail = inline error }` (`R-39`).
* Never blocks the latest page; dismissible by tapping outside.

---

## 8. Viewer

### 8.1 Decision

Runtime-created native views owned by `viewer.lua`, **not** a second Kwik page (`OQ-7`). Reasons:
geometry cannot be changed after create (`C-1`), a page switch is the only rebuild (`C-10`), and
we need to open an arbitrary journey repeatedly from a list. Creating the view at final
geometry sidesteps all three.

### 8.2 Surface

> **Rect and anchoring: see [`JOURNEY-STORE-UI.md`](JOURNEY-STORE-UI.md) §1–§3.** It is normative and
> this snippet is not: `native.newVideo`/`native.newWebView` are addressed by their **centre**, so
> `stageRectMinusStrip()` here has to become `ui.surface()` plus a centre conversion. Passing the
> rect's corner is exactly what produced issue #2.

```lua
function M.open(UI, entry, kind)
  M.close()                                   -- enforce a single surface
  local x, y, w, h = stageRectMinusStrip()    -- bottom strip reserved, C-2
  if kind == "html" then
    local wv = native.newWebView(x, y, w, h)
    wv:request("journeys/"..entry.id.."/journey.html", system.ApplicationSupportDirectory)
    M.surface = wv
  else
    local v = native.newVideo(x, y, w, h)
    v:load("journeys/"..entry.id.."/journey.mp4", system.ApplicationSupportDirectory)
    v:play()
    M.surface = v
  end
  M.chips(UI, entry, kind)                    -- BACK, HTML/VIDEO, FULL?, all in the strip
end
```

* Strip height 34 px, same constant as `custom/fullscreen.lua`, for visual consistency.
* Chips live in `UI.sceneGroup` **inside the strip only**; a Corona object under a native view is
  invisible and untappable (`C-2`), so nothing may overlap.
* `M.close()` removes the native view and the chips, restores the list.
* `FULL` is not offered: the viewer is already full-screen minus the strip. The chip row reads
  `CLOSE | STORY | VIDEO` where the active one is dimmed.

### 8.3 Rotation

`display.contentWidth` does **not** change for `portraitUpsideDown` in this build
(`KNOWN-ISSUES` §1) and native views do not follow the stage transform (§4). On
`orientation`:

```
destroy surface → recompute rect → create surface at the new rect → restore playback position
(for video: capture currentTime before destroy, seek after load; if the position is lost, restart
at 0 and say nothing — acceptable for v1)
```

Debounce ~150 ms to survive the two-event rotation sequence.

### 8.4 What the viewer never does

* Never plays a `partial`/`failed` entry (checked before `open`, again inside).
* Never streams from the network (v1 scope).
* Never writes to the journey folder.

---

## 9. Entitlement — `iap_badger` on stores, Polar on direct builds

### 9.1 Catalogue

```lua
-- custom/journey/config.lua
M.product = "journey_archive"
M.item    = "unlock_journey_archive"      -- the inventory item the gate reads
M.catalogue = {
  products = {
    journey_archive = {
      productNames = {
        apple  = "com.kwiksher.kwik5.journey.archive",
        google = "com.kwiksher.kwik5.journey.archive",
        amazon = "com.kwiksher.kwik5.journey.archive",
      },
      productType = "non-consumable",
      -- fires on purchased AND restored; the single place entitlement is granted
      onPurchase = function() iap.setInventoryValue(M.item, true) end,
      -- fires on a refunded transaction; the gate closes again
      onRefund   = function() iap.removeFromInventory(M.item, true) end,
      simulatorTitle = "Journey Archive",
      simulatorDescription = "Unlock every past journey.",
      simulatorPrice = "$9.99",
    },
  },
  inventoryItems = {
    unlock_journey_archive = { productType = "non-consumable", reportMissingAsZero = true },
  },
}
M.inventoryFile = "journey_store.txt"
M.salt          = "<per-build salt>"          -- never the bookstore's
M.maxRetries    = 3
M.retryDelays   = { 2, 6, 15 }
```

The `product → inventory item` indirection is copied from `kwik4tmplt/components/store/model.lua`
(`onPurchase = function() IAP.setInventoryValue("unlock_"..product) end`) and it earns its keep
(`R-48`):

* `onPurchase(productName, transaction)` fires for **purchased and restored** transactions
  (`iap_badger.lua:1233-1240`), so a restore re-grants through the same line — no separate
  restore bookkeeping.
* `onRefund(productName, transaction)` fires for refunds (`iap_badger.lua:1156-1158`), which is
  the only hook that can revoke.
* Renaming or re-listing the store product does not touch the gate, and the inventory file never
  contains a real store identifier.

> **Vendored-API trap.** `kwik5-plugin`'s bookstore wrapper calls `iap.removeInventoryValue(...)`
> and `iap.addToInventory(...)`; the library exports `removeFromInventory` and
> `addToInventory` (`iap_badger.lua:770,820`). `removeInventoryValue` does not exist — copying
> that call is a runtime `attempt to call a nil value`. Use `removeFromInventory(name, true)`
> for a forced non-consumable removal, and `setInventoryValue(name, true)` to grant.

### 9.2 Init and entitlement

```lua
iap.init{
  catalogue         = M.catalogue,
  filename          = M.inventoryFile,       -- lands in system.DocumentsDirectory (measured, S-0.4)
  salt              = M.salt,
  debugMode         = (system.getInfo("environment") == "simulator"),
  failedListener    = function(item, tx) … end,
  cancelledListener = function(item, tx) … end,
  handleInvalidProductIDs = true,
  googleConvertOwnedPurchaseEvents = true,   -- Android parity, harmless on iOS
}

-- `id` is accepted and ignored in v1: the unlock is global, so every journey is entitled.
-- The parameter exists so a future per-journey or season-pass model widens the same call
-- instead of breaking the façade (see the shape note at the end of §9.8).
function M.entitled(id)
  return iap.getInventoryValue(M.item) == true
end
```

Read the **item** (`unlock_journey_archive`), not the product: `onPurchase` writes the item, so
the gate follows purchase, restore and refund without any listener of ours having to run first.

Set `badHashResponse` explicitly — the default empties the inventory silently, which looks to a
paying user like "my purchase vanished":

```lua
badHashResponse = function()
  print("[journey] store inventory=bad_hash — prompting restore")
  Runtime:dispatchEvent{name = "journey:restore_needed"}
end,
```

The paywall listens for `journey:restore_needed` and shows *Restore purchases* with an
explanation. Do not silently re-grant: a bad hash may be a real tamper attempt.

`iap_badger` reloads the inventory on `init`, hashed with `crypto.md5` + salt — but it **never
saves by itself**: `saveInventory()` is public (`iap_badger.lua:632`) with no internal caller, so
`entitlement.lua` must call it after every grant and every revoke, or the purchase is memory-only
and a relaunch loses it (measured, S-0.4, `KNOWN-ISSUES` §15). The file itself lands in
`system.DocumentsDirectory`, not Application Support: `DefaultLocation` is Documents and
`ValidLocations` admits only Documents/Caches/Temporary (`:291-296`). The *store* is still the
first source of truth; `index.json → entitlement` is the cache that
lets the archive render offline before/without a store round-trip (`R-38`).

Reconciliation rule: if the store says entitled and the index says not, **the store wins**
(save + event); the reverse never unlocks (`R-39`).

### 9.3 Purchase

```lua
function M.purchase(opts)
  if M.purchasing then return end
  M.purchasing = true
  local function done(ok, reason)
    M.purchasing = false
    iap.saveInventory()   -- the library does not persist on its own (KNOWN-ISSUES §15)
    … cache entitlement from iap.getInventoryValue(M.item) … save index …
    Runtime:dispatchEvent{name = "journey:entitlement"}
  end
  iap.purchase(M.product, function(product, transaction)
    -- the catalogue's onPurchase already granted the item before this callback ran
    done(true, "purchase")
  end)
  -- cancelled/failed arrive through the listeners set at init
end
```

Ordering matters and is guaranteed by the library: `onPurchase` runs first
(`iap_badger.lua:1233-1240`), then the transaction is finished, then this "noisy" listener
(`postStoreTransactionCallbackListener`). So by the time `done()` runs, `M.item` is already in the
inventory — never grant here as well, or a refund would leave a stale grant behind.

* `purchase` must be guarded against double taps (the bookstore's spinner is the precedent;
  we use a `purchasing` flag + disabled button, no full-screen spinner).
* The transaction/receipt is **not** trusted locally for anything but the local boolean; see §13.
* `R-42`: if `index_json.save()` fails after a successful purchase, still set the in-memory
  entitlement, emit the event, and log `[journey] store purchase=ok index=save_failed` — the
  inventory file is what survives.

### 9.4 Restore

```lua
iap.restore(false, function(productName, event)
  if event.firstRestoreCallback then ui.restoring = false end
  if productName == M.product then done(true, "restore") end  -- done() saves the inventory
end, failedListener)
```

`false` = do not pass an explicit list (restore every non-consumable in the catalogue).
Idempotent (`R-41`); a restore with nothing to restore calls back with no product and the UI
says "No purchase found for this account".

Refunds arrive on `onRefund` → `removeFromInventory(M.item, true)`, which closes the gate on the
next `entitled()` read **without** a purchase round-trip: `entitlement.lua` compares the item against
the cached `index.entitlement` at boot and whenever the store reports a transaction, and emits
`journey:entitlement` on a change. Downloaded files are left on disk (a refund is not a delete
request); the list simply relocks them (`R-48`).

### 9.5 Price

`iap.loadProducts({M.product}, cb)` once per session, cache `localizedPrice`. On the Simulator
the fake catalogue returns `simulatorPrice`. If nothing answers in ~3 s, the paywall says
"Unlock archive" and the purchase still works (`R-43`).

### 9.6 Android (`C-6`, `OQ-6`)

`iap_badger` v18 requires `plugin.google.iap.billing.v2` on Google, which is Play Billing 5 and
is rejected by Play since 2025-08-31. v1 therefore **does not ship Android**. When Android is
attempted, the plan's phase-8 spike decides between (a) a Billing-7-capable plugin plus a patched
store adapter inside our vendored `iap_badger.lua` (MIT, already an in-repo copy, so patching is
allowed), or (b) a thin `store`-module adapter behind the same `entitlement.lua` façade. The
façade is the only place that changes; nothing outside it may call `iap_badger` directly.

> **Polar on Android?** Only through Google's US programs (`billing choice`, `external content
> links`), which require enrollment, transaction reporting and the Play service fee — not a
> default, and not a "Polar is the MoR everywhere" shortcut. Everywhere else Play Billing is
> mandatory for in-app digital goods.

### 9.7 Entitlement providers — Apple, Google, Polar (and the web build)

"Verify a signed proof, then mint our token" is provider-agnostic (`R-51`). Apple's JWS is one proof of
three; the media gate of §11.4 never learns which one was used.

| build | store rules | provider |
| ----- | ----------- | -------- |
| **Web app** | none | **Polar** (merchant of record handles VAT) |
| **macOS direct** (notarized, not MAS) | none | **Polar** |
| **Windows direct** | none | **Polar** |
| iOS App Store | Apple IAP by default; US storefronts may link out (3.1.1, post-Epic); "reader apps" (books/audio/video) have a defined previously-purchased-content path — App Review's call, not a blog's | StoreKit |
| Mac App Store | same as iOS | StoreKit |
| Google Play | Play Billing mandatory (US `billing choice` / `external content links` require enrollment + service fee) | Play Billing |
| Steam / Epic | their own | out of scope |

#### What each verifier checks (server side, all minting the *same* `?t=`)

| provider | client sends | Worker verifies | refund / revoke signal |
| -------- | ------------ | --------------- | ---------------------- |
| Apple | StoreKit 2 signed transaction (JWS) or transaction id | x5c chain to Apple's root, `bundleId`, `productId`, `environment`, `inAppOwnershipType`; or App Store Server API `GET /inApps/v1/transactions/{id}` | `onRefund` locally + App Store Server Notifications V2 → revoke record |
| Google | `purchaseToken` + `productId` | Play Developer API `purchases.products.get` with a service-account token: `purchaseState == 0`, `acknowledgementState`, `orderId` | RTDN (Pub/Sub) voided purchase → revoke record |
| Polar | `license_key` (+ `activation_id` once activated) | `POST /v1/customer-portal/license-keys/validate` with `{ key, organization_id, activation_id }`, and/or our own record written by the `order.paid` webhook | `refund.created` / `refund.updated` webhook → revoke record |

The Worker endpoints therefore differ only by suffix:

```
POST /v1/entitlement/apple    { jws }                       -> { token, expiresAt, scope }
POST /v1/entitlement/google   { purchaseToken, productId }  -> { token, expiresAt, scope }
POST /v1/entitlement/polar    { licenseKey, activationId? } -> { token, expiresAt, scope }
GET  /v1/journeys/:id/:file?t=<token>                        (unchanged, provider-blind)
```

#### Client seam

```
custom/journey/entitlement.lua        facade: entitled(), purchase(), restore(), activate(key), state()
custom/journey/providers/apple.lua    iap_badger (iOS / MAS)
custom/journey/providers/google.lua   iap_badger + Billing-7 adapter (Android, gated)
custom/journey/providers/polar.lua    license key + activation (web / direct builds)
```

Selection is the same switch `iap_badger` uses — `system.getInfo("targetAppStore")`: `"apple"` →
apple, `"google"`/`"amazon"` → google, **anything else (nil, `"none"`, desktop) → polar**. That
matters because on a notarized macOS or a Win32 build there is *no* store: `iap_badger` warns and
refuses, which is why `iap_badger` cannot be the only path.

`providers/polar.lua` is not new code: `kwik5-siteground/Solar2D/license_manager.lua` (359 lines,
real product code) already implements the client half against Polar's customer-portal API:

| it already does | detail |
| --------------- | ------ |
| `activate(key)` | `POST /v1/customer-portal/license-keys/activate` `{ key, organization_id, label = deviceID, conditions = { major_version = 1 }, meta = { platform } }` → `{ id, license_key_id }` |
| `check()` | `POST …/validate` with `{ key, organization_id, activation_id, conditions }`; 404 clears the activation |
| `deactivate()` | `POST …/deactivate`, 200/204 clears the local record |
| offline | `GRANTED` / `OFFLINE_GRACE` (grace period from `last_validated_epoch`), `NO_NETWORK`, `REVOKED`, `EXPIRED`, `USAGE_EXCEEDED`, `SERVER_ERROR` |
| tamper | activation file is HMAC-wrapped with `secret .. deviceID`; copying it to another machine fails closed |
| sandbox | `baseUrl = https://sandbox-api.polar.sh` vs `https://api.polar.sh` |

So `providers/polar.lua` = that state machine + two additions: (1) on `GRANTED`, ask the Worker
for the media token and cache it with the activation record; (2) surface the state to the
paywall ("license expired", "too many devices") instead of a boolean.

#### Two Polar traps

* **Webhook signature generations.** Secrets created on/after **2026-09-08** are Standard
  Webhooks (Base64 of the `whsec_` suffix as the HMAC key); older secrets are Polar HMAC with the
  literal secret string. A verifier that only implements one generation 403s the other. The
  Worker supports both and pins a post-2026-09-08 secret for new endpoints.
* **The license API is public.** `license-keys/validate` needs only the key + `organization_id`
  — no secret. A client that trusts that call is trusting a public oracle **and** its own
  patched Lua. The Worker must be the one that calls it (or that reads its own webhook record),
  then mint the token. Polar answers "is this key real"; the Worker answers "may this request
  fetch these bytes".

#### Monetization shape — one unlock vs credits (`OQ-15`, **decided**)

> **Decided 2026-12-01: keep the single non-consumable unlock for v1.** One purchase covers every
> archived journey and every journey published afterwards, on every device signed into the same
> store account. No ledger, no credits, no per-item gate. `RD-8` (a server-side ledger) stays
> unplanned until the model itself changes.
>
> Price it as *the archive*, not as *these six files*: the entitlement grows with every publish, and
> the price has to hold for the cadence in `A-6`. This is a pricing conversation, not an engineering
> one — revisit at the first renewal of the price tier, or if publishing slows to the point where
> the archive stops growing.


`R-35` specifies one **non-consumable** product. Concretely that means: **one purchase unlocks
every archived journey — and every journey published later — on every device signed into the same
store account, forever.** The store restores it; our only state is a boolean in the inventory
(`§9.2`) and a token whose scope is "all journey ids" (`§11.4`). No server-side library exists, which
is exactly why `AD-9` could say "no database".

Moving to **credits** would change that sentence, not just the price. A consumable has no store-side
restore — the balance lives wherever we put it:

| | non-consumable (v1) | consumable credits |
| --- | --- | --- |
| restore after reinstall / new device | store does it | **needs our ledger** (KV/D1) + account identity |
| server state | none | balance + per-user owned set + spend log |
| offline | works once downloaded | a credit must be *spent* before the token is minted → download needs the network |
| re-download | free | free **only if** the spend records permanent ownership |
| refund | `onRefund` revokes one boolean | per-purchase refunds against a mixed balance |
| App Review | "unlock the archive" is legible | a currency + a per-item price needs to stay legible |
| work | done | ~3–4 half-days + identity + refund paths (`RD-8`) |

Two facts decide this more than taste:

* **R2 has no egress fees.** The marginal cost of a download is approximately zero, so a
  pay-per-download model is not recovering bandwidth — it is charging for *content production*.
  That argues for per-item *pricing*, not per-transfer *metering*.
* **A token scope is where the model lands technically.** Today `scope = all journey ids` needs no
  state. Per-journey ownership makes the Worker answer "which ids does *this* buyer own", which is
  the ledger again — the single largest hidden cost of any metered model.

If per-item revenue is wanted, the two cheap shapes are:

1. **one non-consumable per journey** — restorable, no ledger, store handles "already bought",
   cost: product churn in App Store Connect and a longer paywall;
2. **a season pass** — one non-consumable covering journeys in a date range, matching a finite
   archive honestly, and the natural upgrade path from "all you can read".

Subscription (`auto-renewable`) is the right answer *if* journeys keep arriving; it is restorable and
needs no ledger, but it commits the product to continuous value — a pricing decision, not an
entitlement one.

**Decided:** the non-consumable, for v1 (`R-35` as written), because `R-61` — a journey is charged at
most once per user, ever — is non-negotiable and per-download credits violate it. If the model ever
changes, the seam is already cut:

| future model | what changes | what does not |
| ------------ | ------------ | ------------- |
| per-journey non-consumables | the catalogue grows one product per journey; `entitled(id)` starts answering per id; row state reads it | index, downloads, viewer, media token (scope stays "the ids this buyer owns" only if ownership is server-side — with non-consumables the store restores it per product, so still no ledger) |
| season pass | one product, `scope` = journey ids inside a date range | the same |
| credits | `RD-8` ledger + identity; credits buy ownership only | the same |

`entitlement.entitled(id)` is therefore the façade signature in v1 (`§5.1`): the argument is
accepted and ignored, so widening the gate later is a change of *behaviour*, not of API.

#### Web app specifically

A browser has no license key to paste and no store. There the entitlement is an **account**:
Polar checkout → `order.paid` webhook → Worker writes `{customer, product, order}` → after the
user proves the email (magic link) or is redirected back with a signed state, the Worker issues
an HttpOnly session, and the same `/v1/…?t=` minting applies. The viewer page and the media gate
are identical to the desktop app; only the proof differs.

---

## 10. Download pipeline

### 10.1 Queue and entry ledger

```
             download(id)              per-file ok
  available ─────────────► downloading ──────────► verifying ──► complete
       ▲                        │  ▲                   │
       │ cancel / fail          │  └── retry (≤3) ◄────┘ short read / 5xx
       └────────────────────────┘                       │ digest mismatch / 4xx
                                                        ▼
                                                     failed
```

* One active journey, FIFO queue; further `download()` calls append (`R-13`).
* One file at a time inside a journey, order: `meta` → `html` → `mp4`
  (meta first so even a failed journey is self-describing on disk). Thumbnails are not journey
  files: they are fetched best-effort during catalog sync into `thumbs/` (`R-54`), independent of
  entitlement and of any download.
* Each file: stage in `TemporaryDirectory` → verify → rename into the journey folder → update
  the index (so a crash between files leaves an accurate `partial` record).

### 10.2 `remote.downloadFile`

```lua
-- returns via callbacks; caller owns retry policy
remote.file{ url = url, name = tmpName, baseDir = system.TemporaryDirectory,
  onProgress = function(got, total) … end,
  onDone = function(bytes) … end,           -- bytes actually written
  onFail = function(kind, status, msg) end } -- kind = "http"|"network"|"io"
```

Implemented with `network.download(url, "GET", listener, { progress = true, timeout = … },
tmpName, system.TemporaryDirectory)`. `os.time()` is appended to the URL as a cache-buster only
when the response is a known CDN-cached object that must not be reused (never for `catalog.json`,
where the ETag matters).

**Timeout semantics matter for large files** (`C-13`). `network.download` is documented as a wrapper over
`network.request` with `params.response`, and its `params.timeout` *defaults to 30 s*
(`lua_definitions/network.lua:45`). On iOS that maps to the URL session's *idle* interval, not a
total transfer budget, so a steady 34 MB transfer is fine while a 30 s stall aborts it. Two rules
follow:

* set an explicit timeout per role — 30 s for `meta`/`html`, **120 s for `mp4`** — and treat a
  timeout as retryable (`R-15`);
* return the `event.requestId` handle to the caller, because `network.cancel(handle)` **does**
  abort a download (`network.lua:16-18`); the earlier "cannot be cancelled" assumption was wrong.

A useful safety property from the same docs: if the server answers with an error body, Solar2D
does *not* write it over the destination file — `event.response` comes back as a string instead.
So a 403 can never clobber a good `.part`; still delete it, so a later retry starts clean.

### 10.3 Verification

| check | mandatory | implementation |
| ----- | --------- | -------------- |
| HTTP 2xx | yes | `event.status` / `event.isError` |
| byte count | yes | `event.bytes`/`onDone(bytes)` vs catalog `bytes` |
| `meta.json` parses and `id`/`date` match the folder | yes | `pcall(json.decode)` |
| sha256 | when the file ≤ 32 MB | `crypto.digest(crypto.sha256, data)`, read file with `io.open(path,"rb")` (`C-7`, `N-2`) |

The 33.7 MB MP4 therefore lands `verified = false` (size only) by default; the HTML (1.7 MB) is
fully verified. This is a deliberate, documented trade-off rather than a silent one: `N-2`
forbids adding 34 MB of Lua string churn on a phone to catch a corruption that HTTPS + size
already makes unlikely. If a build sets `config.verifyAll = true` (macOS/desktop), the MP4 is
hashed too.

### 10.4 Commit

```lua
local function commit(id, role, tmpName, bytes, sha256)
  local dir = paths.journeyDir(id)
  paths.mkdirp(dir)
  local ok = os.rename(paths.tempFile(tmpName), dir .. "/" .. paths.fileName(role))
  if not ok then return false, "io" end
  index_json.recordFile(id, role, bytes, sha256, verified)
  index_json.save()
  return true
end
```

`os.rename` is atomic on the same filesystem; `TemporaryDirectory` and
`ApplicationSupportDirectory` are both inside the app container on iOS, so the rename is a
move, not a copy. If the platform ever puts them on different volumes, the fallback is
copy-to-`.part` inside the journey folder + rename (still atomic within the folder).

### 10.5 Progress

```
percent = (Σ bytes of completed roles + current file got) / Σ bytes of all roles
```

Computed from the catalog's byte counts, so the bar is monotonic even across retries of the
same file. Throttled to 1 update / 100 ms (`R-16`, `N-3`).

### 10.6 Cancel / suspend

* Cancel: `network.cancel(event.requestId)` really aborts the transfer; then delete the staged
  file and mark the entry `pending`. If the handle is already gone the completion is ignored, so
  the code must be safe either way. (`network.cancel` also cancels `network.request`/`upload`.)
* `applicationSuspend`: mark the active entry `pending`, save, drop the queue (a suspended
  download that "completes" is not trustworthy). `applicationResume`: do not auto-resume; show
  "Download interrupted — RETRY" (`US-9`).
* A stale `.part` in the temp dir is deleted on boot.

### 10.7 Big files — resume the transfer, don't re-cut the file

There are two ways to "divide a big file", and only one of them is cheap:

| | **A. Range resume over one object** | **B. Chunk manifest (publisher splits the file)** |
| --- | --- | --- |
| publisher change | none — still one `journey.mp4` | splits into 8 MB parts + `chunks` manifest, per-part hashes |
| storage | one object | one object *and* parts (or parts only) |
| catalog / index | unchanged (`bytes`, `sha256`, one `path`) | new `chunks` role, per-chunk state in the index |
| server | already supports it: R2 + `Accept-Ranges` (§11.2) | same, plus N objects |
| client work | ~1–1.5 days: `network.request` + `Range` + `If-Range` + append | ~4 days: manifest, part loop, per-part verify, cleanup, tests |
| wins | resume, small retries, timeout immunity, survives suspension | the same **plus** per-part integrity (≤ 8 MB hashes) and parallel streams |
| needed when | any file where restarting from 0 hurts — i.e. today's 34 MB | > ~200 MB, or per-part integrity is required |

**A is the 80 % answer, and it needs no schema change** (`R-58`). The Worker already passes R2's `Range`
through, so the client can ask for `bytes=<downloaded>-` after a failure and append:

```lua
-- remote.file{ ... , resume = { offset = n, etag = e } }
network.request(url, "GET", listener, {
  headers  = { Range = "bytes=" .. n .. "-", ["If-Range"] = e },   -- etag guards a republished object
  progress = "download",
  timeout  = 120,
  response = { filename = "chunk.part", baseDirectory = system.TemporaryDirectory },
})
-- on "ended": 200 => the object changed, restart at 0;  206 => append chunk.part to the staged file
```

Three details that bite:

* `network.request` cannot append. Each range lands in its own temp file which is then appended to
  the staged file with a `io.open(…, "ab")` loop in ≤ 4 MB reads — never read the whole file into
  Lua (that is what `N-2` forbids). Verify the append cost on device before claiming resume is
  cheap for a 200 MB file.
* `If-Range` is what stops a half-downloaded old version being glued onto a new one. Because media
  paths are immutable (`A-3`), a mismatch should be rare — which is exactly why it must be handled
  rather than assumed away.
* The index needs `bytesDownloaded` (and the etag it belongs to) so a killed process can resume
  instead of restarting. That is one field, not a manifest.

**Divide the file (B) only when a single object is too big to hash or too slow to finish**: the
per-chunk hash is what makes 1 GB verifiable at all (`crypto.digest` cannot stream, `C-7`), and
parallel streams are a desktop-only nicety. Until then it is publisher work and storage for no
gain — and it does **not** buy progressive playback: `native.newVideo` still needs the finished
file, so a chunked download plays no earlier than a plain one.

Decision rule of thumb: turn on **A** for every journey (a 34 MB restart on a phone is the most
likely real-world failure), and turn on **B** only when a published journey would exceed ~200 MB
(`N-14`) or when someone actually needs parallel fetches.

**B is scheduled, not forgotten:** it is `RD-1` in the plan's post-v1 roadmap, with the trigger
("a journey would exceed 200 MB") written down so the decision does not have to be re-argued.
Until then `N-14` keeps journeys below the size where it would matter, and `R-57` shows an
over-cap entry as unavailable rather than half-downloading it.

### 10.8 Two jobs: the entry ledger is a table, the procedure is a tree

A download run is two different things, and the earlier draft of this section merged them:

| job | question | best tool |
| --- | ------- | --------- |
| **ledger** | *what is this entry right now, and what is legal next?* persisted in `index.json`, read by the UI, grepped by support | the transition table below (R-59) |
| **procedure** | *what work do I do next — which role, which retry, skip or fail — and where do I resume?* | **a behavior tree** (`§10.9`) |

The table is not a competitor to the tree; it is the thing the tree's actions write into. That is
the same split the Options doc records for a guided flow (`tree = policy, FSM = truth`), applied
here because it fits the work just as well.

What would have been a mistake is the bookstore's machinery: SMC → `storeFSM.lua` + `store_sm.lua`
(~1000 generated lines) exists there because it drives *pages* — UI, spinners, scene transitions.
We take a ~120-line tree runtime we own, not that.

So the ledger stays small, pure and testable:

```lua
-- custom/journey/fsm.lua  (pure: no io, no display, no network — N-10)
local M = {}

M.states = { "available", "pending", "downloading", "verifying",
             "retrying", "complete", "stale", "failed" }

-- allowed[from][event] = to
M.allowed = {
  available   = { download = "downloading", queued = "pending" },
  pending     = { download = "downloading", drop = "available" },
  downloading = { received = "verifying", cancel = "pending",
                  suspend = "pending", fail = "failed" },
  verifying   = { ok = "complete", retry = "retrying", fail = "failed" },
  retrying    = { download = "downloading", give_up = "failed" },
  complete    = { stale = "stale", delete = nil },
  stale       = { download = "downloading", delete = nil },
  failed      = { download = "downloading", drop = "available" },
}

-- returns to, nil on an illegal transition — never throws, never guesses
function M.next(from, event)
  local row = M.allowed[from]
  if not row or row[event] == nil then return nil, "illegal " .. tostring(event) .. " from " .. tostring(from) end
  return row[event]
end
```

Invariants the table enforces, and the tests assert:

| # | invariant | why |
| - | --------- | --- |
| 1 | `downloading` and `verifying` are **never persisted** across a process death — boot demotes them to `pending` | a half file is never playable (`US-9`) |
| 2 | every persisted transition goes through `index_json.save()` once, in the same call | one writer, no replay gap (`R-10`) |
| 3 | `next()` returning `nil` is a **bug**, not a user-facing error: log `[journey] fsm illegal …` and drop the event | an illegal event means the caller mis-tracked state, and refusing it must not corrupt the entry |
| 4 | terminal-ish states (`complete`, `stale`, `failed`) keep their files; `delete` is the only transition that removes anything | a failed update must not destroy a working download |
| 5 | no state carries a boolean that another state implies (no `isDownloading` beside `downloading`) | two sources of truth is how the bookstore's FSM grew to 1000 lines |

Logging is the transition itself, so a support log reads as a history:

```
[journey] fsm id=2026-11-24 available --download--> downloading
[journey] fsm id=2026-11-24 downloading --received--> verifying
[journey] fsm id=2026-11-24 verifying --ok--> complete
```

**Docs stay in sync by test, not by discipline.** `tests/fsm_spec.lua` reads
`docs/JOURNEY-STORE-DIAGRAMS.md`, extracts the `stateDiagram-v2` edges of diagram 5, and asserts
they are exactly the edges of `M.allowed`. If someone adds a transition in code without the
diagram — or draws one that the code rejects — the suite fails. That is 20 lines of Lua and it
removes the "the diagram is stale" class of bug entirely.

### 10.9 The procedure is a behavior tree

The imperative downloader (`for role in roles do fetch; verify; commit end`, with retry) is the
part a tree expresses better (`R-60`). Same run, as data:

```lua
-- custom/journey/flow/download.lua
return FALLBACK{
  SEQUENCE{ CONDITION("entry_complete"), ACTION("done") },

  RETRY{ times = 3, delays = { 2, 6, 15 }, child =
    SEQUENCE{
      CONDITION("entitled_or_free"),
      CONDITION("network_reachable"),
      FOR_EACH_ROLE{ roles = {"meta", "html", "mp4"}, child =
        SEQUENCE{
          ACTION("fetch_from_offset"),      -- RUNNING until network.download ends
          CONDITION("bytes_match"),
          CONDITION("sha256_ok_when_small"),
          ACTION("commit_and_record"),      -- os.rename + index record
        }},
      ACTION("mark_complete"),
    }},
}
```

Node vocabulary is the prototype's (`BTree_proto/btree.lua`): `SEQUENCE`, `FALLBACK`, `CONDITION`,
`ACTION`, statuses `SUCCESS` / `FAILED` / `RUNNING`, plus three decorators we need —
`RETRY`, `BEST_EFFORT` (a failing child does not fail the parent) and `FOR_EACH_ROLE` (the loop a
tree cannot express natively). About 120 lines of runtime, written for this app rather than vendored
from the generated prototype, so it is readable and testable (`N-10`).

**It does not need `enterFrame` — and `N-3` forbids it anyway.** A tick is an event:

| tick source | why |
| ----------- | --- |
| `network.download` `ended` / error | the `RUNNING` action finished |
| `network.download` `progress` | progress only; it updates the store, **not** the tree |
| a `timer.performWithDelay` for a retry delay | the `RETRY` decorator's wait |
| boot / `didShow` / `applicationResume` | resume: the tree re-enters from the blackboard |

Because a tick is an event, a stalled run is silent by construction, so the tree gets a
**watchdog**: an action that returns `RUNNING` starts a single timer (120 s for `mp4`, 30 s
otherwise); on expiry it ticks once with a `timeout` fact, which fails that action and lets `RETRY`
handle it. The watchdog is the one place a tree can hang, and it is 15 lines.

State discipline — the rule that keeps the two jobs apart:

* actions may call `downloader` primitives and `fsm.next(...)`; they **may not** write
  `index.json` directly except through `commit_and_record`, which is the same single writer as
  before (`R-10`);
* the tree's blackboard (`{ id, role, offset, attempt }`) is rebuilt from the entry on every
  entry/resume, so a process death loses nothing that is not already in the index;
* the UI reads the ledger and the stores, never the tree. A tree that is stuck looks like
  `downloading` with a stale `bytesDownloaded` — which is exactly what support needs to see.

Cost, honestly: +1 half-day over the imperative version (T-3.9), mostly the watchdog and the
`FOR_EACH_ROLE` decorator. What it buys is that retry, best-effort and role order are *data* a
non-author reads, instead of a nested loop a reader has to trace.

The entitlement side needs no FSM of its own: Polar's states arrive *from the provider*
(`§9.7`, `license_manager.lua`), so `entitlement.lua` contains a mapping, not a machine —
`GRANTED`/`OFFLINE_GRACE` → entitled, everything else → not, plus one reducer for the
`journey:entitlement` and `journey:restore_needed` events. Writing a second state machine there
would mean modelling a machine that already exists on someone else's server.

---

## 11. REST API (Cloudflare Worker + R2)

### 11.0 Hostname and routing — the one name that ships

Three different things get called "the Cloudflare endpoint", and only one of them belongs in the app:

| endpoint | what it is | used here? |
| -------- | ---------- | ---------- |
| `journey-api.<account>.workers.dev` | the default host every Worker gets for free | **fallback only** (`OQ-9`) |
| `pub-<hash>.r2.dev`, or an R2 bucket made public | the bucket exposed directly | **never** — the bucket has no public URL (`R-50`) |
| `journeys.kwiksher.com` (any custom domain) routed to the Worker | DNS in front of the Worker | **chosen** |

Why the custom domain, given the Worker already has a URL:

* **`apiBase` ships inside the app.** It is written into `custom/config/env/prod.lua` and lives in
  builds that are already on devices, so it is a contract, not a setting. A name you control can be
  re-pointed later (R2 → S3, Worker → another host, Cloudflare → something else) with **no app
  release** — only a DNS change. `*.workers.dev` bakes the vendor subdomain into the binary.
* **`workers.dev` is shared infrastructure.** It is blocked on some corporate, education and
  regional networks, and routing the product through it means the app fails where the custom name
  would not.
* **WAF, cache and rate-limit rules are scoped to a zone (or a custom domain),** not to
  `workers.dev`. The abuse controls in `§11.4` live on the hostname.
* **Symmetry.** `journeys.stage.…` and `journeys.…` make the environment table uniform; a
  `workers.dev` host per environment is a second naming scheme to remember.

What it does **not** buy: security. The hostname is public, appears in every catalog URL and in
`catalog.baseUrl`, and is not a secret. It is routing.

If DNS is not available (`OQ-9`), nothing else changes: `apiBase` becomes
`https://journey-api.<account>.workers.dev/v1`, and the only other edit is whatever network
allow-list the build needs. That is why the hostname is an open question and not an architecture
decision.

If large artifacts ever go **direct to R2** with presigned URLs (`RD-1`), they get a *separate*
host — `media.kwiksher.com` — so media caching and rate limits stay independent of the API. Nothing
in v1 needs that: every byte goes through the Worker.

### 11.1 Routes

| method | path | 200 body | notes |
| ------ | ---- | -------- | ----- |
| GET | `/v1/catalog` | `catalog.json` | `ETag`, `If-None-Match` → 304 |
| GET | `/v1/journeys/:id/meta.json` | file | |
| GET | `/v1/journeys/:id/journey.html` | file | `text/html; charset=utf-8` |
| GET | `/v1/journeys/:id/journey.mp4` | file | `Accept-Ranges: bytes`, 206 on Range |
| GET | `/v1/thumbs/:id.jpg` | file | **public** (no token), `image/jpeg` (`R-54`) |
| HEAD | any of the above | headers only | same `Content-Length`/`ETag` |
| POST | `/v1/entitlement` | `{ token, expiresAt }` | phase 2 only (§13) |

Every media URL is exactly `baseUrl .. "/" .. catalog.files[role].path` — no client-side path
construction (`R-9`, §4.2).

### 11.2 Headers

```
catalog:    Cache-Control: public, max-age=300
            ETag: W/"<generatedAt sha1>"
media:      Cache-Control: public, max-age=31536000, immutable
            ETag: "<r2 httpEtag>"
            Accept-Ranges: bytes
            Content-Type: text/html | video/mp4 | application/json | image/jpeg
            Access-Control-Allow-Origin: *
            X-Content-Type-Options: nosniff
errors:     Cache-Control: no-store
```

### 11.3 Errors

```json
{ "error": { "code": "not_found", "message": "journey 2026-12-01 not in catalog", "requestId": "…" } }
```

| status | code | when |
| ------ | ---- | ---- |
| 404 | `not_found` | no such journey or role |
| 400 | `bad_request` | malformed id (must be `\d{4}-\d{2}-\d{2}(-\d+)?`) |
| 401/403 | `unauthorized` / `forbidden` | phase 2 token missing/expired/out of scope |
| 416 | `range_not_satisfiable` | Range beyond EOF |
| 429 | `rate_limited` | more than 60 catalog requests / minute / IP |
| 503 | `upstream` | R2 binding error |

### 11.4 Worker shape and what it actually checks

```ts
export interface Env {
  BUCKET: R2Bucket
  CATALOG_KEY: string
  SIGNING_SECRET: string         // required: media fails closed without it
  ALLOW_OPEN_MEDIA?: string      // "true" ONLY on a local dev Worker, never deployed
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url)
    if (req.method === "GET" && url.pathname === "/v1/catalog") return catalog(req, env)
    const m = url.pathname.match(/^\/v1\/journeys\/([\w.-]+)\/([a-z]+\.(?:html|mp4|json|jpg))$/)
    if (m && (req.method === "GET" || req.method === "HEAD")) {
      if (!validId(m[1])) return json(400, "bad_request", "malformed journey id")
      if (env.ALLOW_OPEN_MEDIA !== "true" && !(await authorized(req, env, m[1]))) {
        return json(403, "forbidden", "missing or expired download token")
      }
      return media(req, env, m[1], m[2])
    }
    return json(404, "not_found", "no route")
  },
}
```

**Fail closed.** The default Worker refuses every media request without a valid token; open
media exists only behind an explicit `ALLOW_OPEN_MEDIA=true` on a local `wrangler dev`
instance. A missing or mis-typed secret therefore breaks downloads loudly in staging — it never
silently publishes the archive (`R-50`, `RS-12`).

What is checked, per layer — this is the whole authorization story and nothing else:

One route is deliberately **outside** the gate: `GET /v1/thumbs/:id.jpg` (and the catalog) are
public, because a locked list has to show its artwork (`R-54`). Everything under
`/v1/journeys/` is paid media and needs a token.

| layer | `ALLOW_OPEN_MEDIA=true` (local dev only) | deployed (token) |
| ----- | --------------- | --------------- |
| TLS + host | Cloudflare cert for the custom domain; disable the `*.workers.dev` route so there is exactly one host | same |
| path shape | `id` matches `^\d{4}-\d{2}-\d{2}(-\d+)?$`, file name is one of the four roles → 400 otherwise | same |
| entitlement | **nothing.** No receipt, no token, no check | `?t=` JWT: signature, `exp`, `nbf`, `sub`, `scope` contains this id, `jti` not revoked → 403 otherwise |
| object | `BUCKET.get(key)` returns null → 404 | same, **after** the token passes |
| client | `journey.entitled()` hides the button (`R-26`) — UI only, bypassable with `curl` | unchanged; the token is the boundary |

**Stateless by default, and that is enough for the app.** A desktop/mobile request carries a
provider proof; the Worker verifies it, mints a token, and forgets. It keeps no user record,
because the provider already keeps one: Polar's license state, Apple's transaction, Google's
purchase state. It reads `catalog.json` only when a `scope` check needs the journey list (cached
by Cloudflare).

The **web viewer** (§20) is the one case that needs state — an order record and a session — and
it gets a KV namespace, not a second Worker. That is the only stateful mode; the desktop path
must not depend on it.

### 11.5 Development backend

`python3 -m http.server -d out 8088` serving an `out/` tree laid out as
`out/v1/catalog` + `out/v1/journeys/<id>/…` is the dev backend. Same paths, no Worker. That is
the whole reason `remote.lua` builds URLs from `catalog.files[role].path`.

### 11.6 No zip — deliberately

A downloadable is **three plain files**, not an archive: `meta.json`, `journey.html`,
`journey.mp4`, each fetched with its own `Content-Length`, `ETag` and progress callback. The
thumbnail is a fourth file but a different kind of object — public art cached at sync (`R-54`),
not part of the paid bundle.

The Kwik bookstore does the opposite — BookServer zips page assets to `p<page>/<asset>.zip`
(`BookServer/compress_assets`) and `downloadManager` unpacks them with `plugin.zip` — because a
book *page* is hundreds of small images. A journey is two large, already-compressed files, and
zipping them would cost more than it saves:

| reason | detail |
| ------ | ------ |
| nothing can read a member | `native.newVideo` cannot play out of an archive and `webView:request` cannot `file://` a member — you must unpack to disk first, so the zip adds a full copy of 34 MB per journey |
| all-or-nothing | one blob gives no per-file progress, no partial commit, no per-file byte check; the current design commits `meta` → `html` → `mp4` independently and records each (`R-10`) |
| no compression win | MP4/H.264 is already entropy-coded; a deflate pass gains ~0 % and costs CPU on device |
| worse integrity story | the catalog carries `bytes` + `sha256` per file; inside a zip only the archive is checked, and 34 MB is already at the hashing limit (`N-2`) |
| one less failure mode | an interrupted zip is one unusable file; an interrupted journey is a `partial` record that retries file by file |

**When zip comes back:** if a journey ever grows into many assets per entry (per-chapter HTML,
images, fonts), that entry's `files` gains one `bundle.zip` role, `plugin.zip` (already declared
in `build.settings`) unpacks it with `dstBaseDir = system.ApplicationSupportDirectory`, and
everything else — index, state machine, verification, delete — stays as it is. It is a new
*role*, not a new pipeline.

---

## 12. Publishing

`Scripts/journey_publish.py` (mirrors the repo's existing Python tooling and `--check` gate
convention):

```
journey_publish.py --src out/2026-12-01 --date 2026-12-01 [--title …] [--free] [--upload]
journey_publish.py --check            # validates catalog.json + every referenced file
```

Steps per run:

1. Require `journey.html` and `journey.mp4` in `--src`.
2. Probe the MP4 (`ffprobe -show_entries format=duration`), extract `thumb.jpg`
   (`ffmpeg -ss 2 -frames:v 1 -vf scale=640:-2`).
3. Title = `--title`, else the HTML `<title>`, else the date.
4. Assert the HTML is self-contained: no `src=`/`href=` starting with `http`/`//` outside
   anchors (the nav links to kwiksher.com are allowed; a `<script src>` is not) (`A-1`).
5. Write `out/2026-12-01/meta.json` with `bytes`/`sha256` per role.
6. Upsert this entry in `catalog.json`, set `latest` to the greatest date, validate that
   `latest` exists, sort descending.
7. Upload with `rclone copy` or `wrangler r2 object put`; media paths are immutable
   (`--if-none-match` / no-clobber), `catalog.json` is the only mutable object. Media go to
   `journeys/<id>/…`; the thumbnail goes to `thumbs/<id>.jpg`, which is the one public prefix
   (`R-54`) and therefore the one prefix a cache may hold for a long time.

CI gate: `--check` runs on every PR that touches `out/` or the script, plus a Worker test that
serves the fixture catalog and asserts headers/304/Range.

### 12.1 Credentials — where each one lives

The app ships **no** Cloudflare credential of any kind; it only holds URLs (and, in phase 2, a
short-lived token minted by the Worker). Everything secret lives on the operator's machine or
in Cloudflare.

That holds because the client never speaks the S3 API: it calls the Worker over HTTPS, and the
Worker reaches the bucket through a binding. The R2 key pair exists for one caller only — the
publisher — and there is no code path in the app that could use it. Phase 2's download token is
**not** a key: it is minted per install after a receipt check, expires in an hour, names the
journeys it may fetch, and is revoked by changing a Worker secret rather than by shipping a
build. A presigned S3 URL would be the opposite — it requires the secret on the device — and is
explicitly not an option (`AD-9`, `N-13`).

| credential | used by | stored in | never in |
| ---------- | ------- | --------- | -------- |
| Cloudflare API token (deploy Worker, R2 admin) | `wrangler deploy`, CI | `wrangler login` OAuth on a dev box (`~/.wrangler/config/`), or `CLOUDFLARE_API_TOKEN` in GitHub Actions secrets, scoped to the account, this one Worker and this one bucket | repo, app bundle, `wrangler.toml` |
| R2 S3 credentials (`Access Key ID` + `Secret Access Key`, or the R2 token pair) | the publisher's upload step (`rclone`, `boto3`, `wrangler r2 object put`) | operator keychain — `~/.config/rclone/rclone.conf` (mode 600) or `R2_ACCESS_KEY_ID` / `R2_SECRET_ACCESS_KEY` in the environment at run time; CI: repository secrets | `journey_publish.py`, `out/`, git history |
| Worker → R2 access | the Worker | **nothing** — an R2 *binding* (`env.BUCKET`) in the account. There is no key to leak, and the bucket has no public URL | — |
| media-token signing secret (phase 2) | the Worker | `wrangler secret put SIGNING_SECRET` (encrypted at Cloudflare, exposed as `env.SIGNING_SECRET`) | `wrangler.toml` (committed), `src/` |
| Apple receipt validation (phase 2): `APPLE_KEY_ID`, `APPLE_ISSUER_ID`, `APPLE_PRIVATE_KEY` (`.p8`) | the Worker | `wrangler secret put …` per secret | repo, `src/`, the app |
| Google Play verification: `PLAY_SERVICE_ACCOUNT_JSON` (or its fields) | the Worker | `wrangler secret put` (a service account with `androidpublisher` scope — server-side only, never shipped) | repo, app, `wrangler.toml` |
| Polar: `POLAR_ACCESS_TOKEN` + `POLAR_WEBHOOK_SECRET` + `POLAR_ORGANIZATION_ID` | the Worker (validate, webhook). The **client** needs only `organization_id`, which is public | Worker secrets (token, webhook secret); `organization_id` may live in app config | the access token and webhook secret must never reach the app |
| Polar sandbox equivalents | dev Worker | `wrangler dev` `.dev.vars`, `https://sandbox-api.polar.sh` | any committed file |
| App Store Connect / Play Console product ids | the app | `config.lua` — **public** identifiers, not secrets | — |
| `iap_badger` salt | the app | the source, because it must be; it only makes the local inventory file non-trivial to edit and is **not** a security boundary (§13) | treated as a secret |

`.gitignore` must cover `out/`, `.dev.vars` (wrangler's local secret file — the usual leak) and
any copied `rclone.conf`. The three app targets (`dev`, `stage`, `prod`) and the local static server
that stands in for Cloudflare during development are specified in
[`JOURNEY-STORE-ENVIRONMENTS.md`](JOURNEY-STORE-ENVIRONMENTS.md). `journey_publish.py --upload` reads credentials from the environment
only; it never writes them into `out/` or `catalog.json`.

---

## 13. Security model

| threat | v1 (client gate) | before public launch (recommended) |
| ------ | ---------------- | ----------------------------------- |
| Reader crafts `index.json` to unlock | possible | unchanged locally, but the media is still inaccessible: it cannot download without a server token, and it has no files |
| Shared media URL | anyone with the URL can fetch | media requires `?t=<JWT>` (exp ≤ 1 h, `sub` = install id, `scope` = journey ids); Worker verifies and rejects 403 |
| Enumerate the archive by walking dates | trivial: ids *are* dates, so `for d in 2025-01-01 …` fetches every journey from an open bucket | the token path (§11.4). If v1 must stay open for a while, add an opaque path segment (`journeys/j-<16 hex>/…`) generated at publish — that is obscurity, not control, and it must not be presented as otherwise |
| Replay of a token | n/a | short expiry + `sub` binding + Cloudflare rate limit |
| Fake store receipt | `iap_badger` debug mode is Simulator-only; on device the store validates | per provider: Apple JWS chain; Google `purchases.products.get`; Polar `license-keys/validate` **called by the Worker**, never trusted from the client (§9.7) |
| Reused Polar license key | the key alone is not an entitlement: activations are per-install and capped | Worker records `activation_id`; a fourth device fails `USAGE_EXCEEDED` until one is deactivated |
| Tampered inventory file | `iap_badger` hash + salt (device-local) | irrelevant once the server is the gate |
| License key found in a file on disk | `index.json` never contains it (`R-53`); the key lives only in `polar_activation.json`, HMAC-bound to `deviceID`; a copied file fails closed and Polar caps activations | same; the server still refuses to mint without a valid activation |
| Credential in the shipped binary | none exists to leak (`N-13`): the app has URLs, public product ids and the inventory salt only; the Worker reaches R2 through a binding, not a key | unchanged |

The one secret that necessarily ships is the `iap_badger` salt, and it is not a boundary: it only
makes the local inventory file non-trivial to edit. Recovering the salt yields nothing but the
ability to flip a local boolean — which the media gate ignores.

Design rules that keep the upgrade cheap:

* `providers/apple.lua` and `providers/google.lua` are the only modules that know `iap_badger`;
  `providers/polar.lua` is the only one that knows Polar's license API. The token enters
  `remote.lua` as a `config.auth` callback, not as a new code path.
* `remote.lua` already takes a URL per file; adding `?t=` is one line at the call site.
* The catalog stays **public** (titles/dates/thumbs are marketing); only the media is gated.
* v1's open media is a development/beta posture, not a product posture: the ids are dates, so an
  open bucket makes the whole archive enumerable in a dozen `curl` calls. Nothing in the client
  changes when the token lands — `entitlement.lua` mints, `remote.lua` attaches, the Worker checks.

**What no scheme here prevents.** Once a buyer has `journey.mp4` on disk, they can copy it
anywhere. There is no DRM in scope, and an encrypted/segmented pipeline would cost more than the
archive earns. The achievable goal is narrower and worth stating plainly:

1. nobody who has not paid can *enumerate* or fetch the archive (token + private bucket),
2. every fetch is attributable to an install (`sub`), and
3. a leaked URL stops working within the hour (`exp`).

If redistribution ever becomes a real problem, the honest answers are per-install watermarking
(a server-side transcode that stamps the fetch) or accepting it — not client-side DRM.

Encryption at rest (`RD-9`, assessed in `JOURNEY-STORE-OPTIONS.md` §4) does not change this model:
`native.newVideo` and `webView:request` both need a real file, so a decrypted copy exists on disk
while it plays. It shortens the window and stops a shared archive from working for another install;
it does not stop a determined user, and it must not be described to a buyer as if it did.

**Review exposure.** Selling an IAP that gates content which is freely downloadable is exactly
the shape App Store Review Guideline 3.1.1 rejects: the purchase must actually unlock something.
A reviewer who finds `/v1/journeys/<date>/journey.mp4` open while the app demands $x.xx is
entitled to reject the build. That is a shipping risk, not just a piracy one (`RS-12`).

---

## 14. Failure and recovery matrix

| failure | detection | index state | UI | recovery |
| ------- | --------- | ----------- | -- | -------- |
| offline, first run | `network.download` error | unchanged | latest + empty archive + "Connect to see the archive" | refresh |
| catalog 304 | `event.status == 304` | `catalog.etag` unchanged | nothing | – |
| catalog 5xx | status | unchanged | offline pill | next boot |
| catalog malformed | `json.decode` fails | keep old catalog | offline pill | next boot; log |
| index corrupt | decode fails | quarantine `index.json.bad`, rebuild from folders | none (self-heal) | `R-6` |
| file 404 | status 404 | `failed` + `lastError="unavailable"` | "Unavailable" | publisher fix |
| file 5xx/timeout | status/nil | `failed` after retries | "RETRY" | manual or next attempt |
| short read | bytes mismatch | `partial` → retry | progress resets | automatic ≤ 3 |
| digest mismatch | sha256 | delete staged file | "Corrupt download" | manual |
| disk full | `io`/rename fails | `failed` + `space` | "Not enough space" | after delete |
| process killed | boot | `downloading` → `pending` | "RETRY" | manual |
| folder without index | boot scan | adopt | normal | `R-5` |
| index without folder | boot scan | demote to `pending` | "GET" | re-download |
| entry complete but catalog changed | sync | `stale` | "UPDATE" | re-download |
| purchase success, save fails | `pcall` | entitlement in memory + event | unlocked | next save |

---

## 15. Lifecycle and concurrency

* Single app instance is assumed. A second instance writing the same `index.json` is out of
  scope; the atomic rename keeps the file valid, the contents are last-writer-wins.
* Suspend/resume as in §10.6.
* The module installs at most one `Runtime` listener per event and removes it in `shutdown()`
  (tests, and `main.lua`'s `env.restore` path).
* No `enterFrame` handlers. All timers are named and cancelled on `didHide`.

---

## 16. Logging

One prefix, greppable, no PII (`R-19`, `N-11`):

```
[journey] boot schema=1 entries=3 entitled=true catalog=cached
[journey] index rebuild folders=3 adopted=1 demoted=0
[journey] catalog status=200 etag=W/"8f3c" journeys=4 changed=true
[journey] dl id=2026-11-24 role=meta status=200 bytes=512/512 ms=88 result=ok
[journey] dl id=2026-11-24 role=mp4  status=200 bytes=33745669/33745669 ms=4180 result=ok
[journey] dl id=2026-11-24 result=complete verified=size
[journey] latest source=downloaded id=2026-12-01 mode=layers
[journey] store purchase=ok product=journey_archive
[journey] store refund product=journey_archive item=removed
[journey] viewer open id=2026-11-24 kind=html surface=webview
```

---

## 17. Testing

| layer | how |
| ----- | --- |
| pure modules (`paths`, `index_json`, `catalog`, `format`) | headless Lua 5.4 harness in `tests/` with a fake `system`/`io`; no Simulator |
| downloader | fake `remote` module injected (dependency seam: `downloader.new{ remote = fake }`) driving every row of §14 |
| archive view model | fixtures: 0 entries, 1 locked, mixed states, stale, duplicate-date ids |
| REST API | `vitest` + `miniflare` with the R2 binding; asserts ETag/304, Range/206, 404 shape, id validation |
| publisher | `--check` against `fixtures/journeys/` and a golden `catalog.json` |
| Simulator (manual + scripted) | `kwik run .` with `env.mode = "development"` and `apiBase = http://127.0.0.1:8088/v1`; OS-level `screencapture` for evidence (`C-9`) |
| device | TestFlight purchase + restore on a sandbox Apple ID |

The fixture journey (R-46): 12 KB HTML with the same self-contained shape and a 2-second
320×180 H.264 clip, so a download test costs ~200 KB instead of 34 MB.

---

## 18. Architecture decisions

| id | decision | alternative rejected | why |
| -- | -------- | --------------------- | --- |
| AD-1 | Vendor the module in `custom/journey/` and register it via `setCustomModule` | a new Kwik page with generated layers | `C-4` (generated files), `C-5` (onInit), and the UI must react to download state |
| AD-2 | Point the two replacement layers at Application Support per layer (`sourceMode = "layers"`) | flip the shared props per page, as Kwik 4 does with `_K.systemDir` | smallest change that keeps the exporter's page working; a page-wide flip feeds *every* layer class (images, sprites, audio) and silently blanks the ones that are not in the downloaded folder. Measured precedent and the page-mode fallback are in §6.3; S-0.3 compares them |
| AD-3 | Fixed file names inside `journeys/<id>/` | keep server paths locally | the latest binding and the viewer need one predictable path; roles still come from the catalog |
| AD-4 | `index.json` at Application Support root, content under `journeys/` | index inside `journeys/`, or one file per journey | the requirement says root; the parent folder keeps other Kwik files legible (`OQ-10`) |
| AD-5 | Viewer is a runtime native overlay, not a page | second Kwik page per journey | `C-1`, `C-10`: a native view must be created at final size anyway, and a list must open any journey |
| AD-6 | Downloads are sequential | parallel downloads | requirement; also one decoder + one web view is all this app can usefully show |
| AD-7 | Size check mandatory, sha256 conditional | always hash | `C-7` (no streaming digest), `N-2` (memory); HTML is hashed, MP4 is not by default |
| AD-8 | Store libraries behind `entitlement.lua` + `providers/` | call `iap_badger` from components, or adopt the bookstore page | one seam makes the Android billing replacement, the Polar path and any server entitlement possible without touching UI or download code |
| AD-9 | Static-manifest REST API (no database) | a per-user library service | scope: content is the same for every buyer; the only secret is the media |
| AD-10 | Public catalog, gated media (phase 2) | gate everything | titles/thumbs are the shop window; gating them costs UX for no security |
| AD-11 | Entitlement gate reads an inventory item (`unlock_journey_archive`) written by the catalogue's `onPurchase`/`onRefund` hooks | read the product id directly, as the Kwik 5 bookstore does | one line grants on purchase *and* restore and revokes on refund (`R-48`), and the inventory never stores a real store identifier. Precedent: `kwik4tmplt/components/store/model.lua` |
| AD-12 | Base-dir switch is `sourceMode = "layers"` by default, `"page"` kept as a measured fallback | Kwik 4's global `_K.systemDir` flip only | a page-wide flip is all-or-nothing across every layer class and needs a restore nobody in Kwik 4 had to write; the per-layer switch touches exactly the two native slots (§6.3) |
| AD-13 | One entitlement id + one media token, many providers behind `providers/` | iap_badger only, or a provider per build flavour | Apple, Google and Polar produce different proofs, but the *gate* is the same; and `iap_badger` refuses on desktop builds where there is no store at all (§9.7) |
| AD-16 | Serve the API from a **custom domain** (`journeys.kwiksher.com`) in front of the Worker; `*.workers.dev` only as a fallback, and an R2 public bucket never | `workers.dev` everywhere | `apiBase` ships in the app, so the host is a long-lived contract: a custom name can be re-pointed without a release. `workers.dev` is also blocked on some networks and cannot carry zone-scoped WAF/rate limits. Neither choice is a security control (§11.0) |
| AD-14 | Polar is the MoR for direct builds and the web viewer, never inside an App Store or Play listing | "Polar everywhere" | store rules mandate their own billing for in-app digital goods; the reader-app / US-link routes are review negotiations, not switches (§9.7, `OQ-12`) |
| AD-15 | One non-consumable unlock ("the archive", incl. future journeys) for v1 | credits, per-journey products, a season pass, a subscription | restores through the store with zero server state, and satisfies `R-61` (charged at most once) by construction. Credits need a balance ledger (`RD-8`) and make the token scope stateful; per-item revenue remains available later through the `entitled(id)` seam (`§9.8`) |

---

## 19. Risks

| id | risk | likelihood | impact | mitigation |
| -- | ---- | ---------- | ------ | ---------- |
| RS-1 | `native.newWebView:request(path, system.ApplicationSupportDirectory)` refuses non-resource paths on some platform | medium | viewer dead | phase-0 spike on Simulator + device; fallback: copy into `DocumentsDirectory` and request from there (still app-private) |
| RS-2 | `native.newVideo:load(path, ApplicationSupportDirectory)` fails or stutters for 34 MB | low | video dead | spike; fallback `media.newVideo` with an absolute path, or copy into `Documents` |
| RS-3 | Android billing (`C-6`) | high | no Android release | gate the release; phase-8 adapter decision behind `providers/google.lua` |
| RS-4 | iCloud backup bloat on iOS (Application Support is backed up) | medium | user complaints, App Review questions | storage cap + delete (`R-12`), documented; consider `CachesDirectory` for media if backup size becomes a finding |
| RS-5 | 34 MB per journey on cellular | medium | surprise data use | confirm dialog above 20 MB, per-file progress, `R-27` |
| RS-6 | Paywall copy/price wrong in a store region | low | bad purchase UX | `localizedPrice` with a neutral fallback (`R-43`) |
| RS-7 | Publisher uploads a broken journey | medium | app shows a blank card | `--check` gate, size/sha in the catalog, `failed` state isolation |
| RS-8 | Rotation recreates the native view on every event, flicker | medium | cosmetic | 150 ms debounce, remember playback position |
| RS-9 | Index and disk drift after a kill | medium | "downloaded" card that will not play | boot reconcile (`R-5`), `complete` requires files on disk at open time |
| RS-10 | Copying the bookstore wrapper calls `iap.removeInventoryValue`, which does not exist in v18 | high if copied | runtime crash on refund/relock | use `removeFromInventory(name, true)`; the trap is called out in §9.1 |
| RS-11 | Page mode (`sourceMode = "page"`) leaves `UI.props.systemDir` on ApplicationSupport | medium | every image on the next page silently missing | restore in the flipping page's `didShow` (`R-49`); `layers` mode is the default because it has no global to leak |
| RS-12 | Open media makes the paid archive free, and exposes the IAP to App Review 3.1.1 | high if left open | revenue + rejection | worker mints/checks tokens from the first deployment (§11.4, `R-50`); `ALLOW_OPEN_MEDIA` exists only on a local dev Worker |

---

## 20. The web viewer (scope boundary)

The web app is a **sibling deliverable that shares the API**, not a second client in this module.
It exists so the same journeys can be read in a browser, and it constrains the API in four ways
that are already in the design — stated here so nobody "optimises" them away:

| constraint | why |
| ---------- | --- |
| `?t=` token in the query string, not a header | a `<video src>` / iframe cannot set an `Authorization` header |
| `Range`, `Accept-Ranges`, `Content-Length` on media | browsers seek; a player that cannot range-request a 34 MB file is unusable |
| `Access-Control-Allow-Origin` on catalog, thumbs **and** media | the viewer may be on a different origin than the API |
| `private, no-store` on tokenised media | a shared CDN cache must never serve one user's tokenised URL to another (§11.2) |

Flow: Polar checkout → `order.paid` webhook → KV record keyed by customer/email → magic-link or
signed return URL → HttpOnly session cookie → page asks the Worker for a short-lived media token
and embeds it. No license key is typed in a browser; there is no local file cache to protect,
and the same three rules from §13 apply (no enumeration, attributable, short expiry).

Everything else in this document — index, downloader, viewer, providers — is the Solar2D client
and does not run on the web.
