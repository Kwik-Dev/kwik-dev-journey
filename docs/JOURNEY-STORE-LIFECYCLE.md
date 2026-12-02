# Journey Store — the content lifecycle, end to end

**What this is.** One trip through the product: a journey is packaged and uploaded, the app learns about
it, downloads it as the latest, plays it, closes it, and — when a newer journey is published — the
previous one becomes an archive row. Three diagrams, then a table saying which document owns each
step's rules.

**What this is not.** The per-file download state machine. That is
[`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md) §10.1 and
[`JOURNEY-STORE-DIAGRAMS.md`](JOURNEY-STORE-DIAGRAMS.md) #5, and `custom/journey/fsm.lua` is
doc-parity tested against the picture. This document shows where that machine sits in the larger
trip; if the two ever disagree about a download transition, diagram 5 wins.

Pictures: `docs/img/journey-store-lifecycle-{a,b,c}.png` (rendered from the blocks below with
`npx -y @mermaid-js/mermaid-cli`).

---

## A. The whole trip, three lanes

![the whole trip: publisher, server, device](img/journey-store-lifecycle-a.png)

```mermaid
flowchart LR
    subgraph PUB["Publisher — author machine"]
        direction TB
        P1["journey.html<br/>journey.mp4<br/>thumb.jpg"] --> P2["journey_publish.py --src<br/>probe mp4 · sha256 · meta.json"]
        P2 --> P3["out/v1/<br/>journeys/&lt;id&gt;/*<br/>catalog.json"]
        P3 --> P4{"--upload<br/>(phase 7)"}
    end

    subgraph SRV["Server"]
        direction TB
        S1["private bucket — no public URL<br/>R-50: media fails closed"] --> S2["Worker<br/>/v1/catalog · media + token"]
    end

    subgraph DEV["Device — Simulator"]
        direction TB
        D1["boot → sync()<br/>conditional GET, ETag"] --> D2["catalog merged into index.json<br/>every entry = available"]
        D2 --> D3["latest page binds a file<br/>layers.bind() — R-20"]
        D2 --> D4["download(id)<br/>§10.1 ledger"]
        D4 -->|"rename + index write"| D5["complete<br/>journeys/&lt;id&gt;/"]
        D5 --> D3
        D3 --> D6["viewer.open(id)<br/>STORY ↔ VIDEO"]
        D6 -->|"CLOSE chip · or leaving the page"| D7["surface destroyed<br/>page chrome back"]
        D5 --> D8["archive row<br/>OPEN / UPDATE"]
    end

    P4 -->|"upload"| S1
    S2 -->|"GET catalog"| D1
    D4 -->|"GET media + token"| S2
    D2 -.->|"locked: paywall"| D8
```

Read it left to right: the publisher produces a tree, the server keeps it private, and the device has
exactly two ways in — the catalog (public, cached with an ETag) and the media (token, fails closed).
Everything the app shows afterwards is one of its own records, not a network call.

## B. The same trip as a conversation

![the same trip as a sequence](img/journey-store-lifecycle-b.png)

```mermaid
sequenceDiagram
    autonumber
    participant Pub as Publisher
    participant Srv as R2 + Worker
    participant App as App (boot / sync)
    participant Page as latest page
    participant View as viewer
    participant Arc as archive grid

    Pub->>Srv: journey_publish.py --src … --upload
    Note over Srv: journeys/<id>/{meta,html,mp4}<br/>catalog.json {latest, journeys[]}

    App->>Srv: GET /v1/catalog (If-None-Match)
    Srv-->>App: 200 catalog, or 304 not modified
    App->>App: merge → index.json, entry = available
    App->>Srv: thumbs (best effort, public, R-54)

    Note over App: latest is advertised, nothing is downloaded yet
    App->>Srv: download(latest) — meta → html → mp4, each with a token
    Srv-->>App: bytes (403 without a token)
    App->>App: stage → verify → rename → index write
    Note over App: record = complete

    Page->>App: layers.source() → downloaded <id>
    Page->>Page: the page's own video/web slot, file repointed
    App->>View: viewer.open(id, "html")
    View->>View: backdrop + surface at the surface centre
    App->>View: show("video") — the web view is PARKED, not destroyed
    App->>View: show("html") — the movie is parked, playback position kept
    View->>App: close() — CLOSE chip, or the page's didHide
    Note over View: surfaces destroyed, page chrome back

    Pub->>Srv: publish a NEWER journey — catalog.latest moves
    App->>Srv: next sync
    App->>Arc: the previous journey is now a row (still complete, OPEN)
    Page->>Page: NEW JOURNEY READY → download → rebind
```

## C. What a single journey is, over time

![a journey's role over time](img/journey-store-lifecycle-c.png)

The state machine in diagram 5 tracks **files**. This one tracks **the journey's role in the UI**,
which is the thing that changes when a newer one is published.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Advertised: appears in catalog.json

    Advertised --> Locked: not entitled
    Locked --> Downloading: paywall → purchase → download
    Advertised --> Downloading: entitled (or free)

    Downloading --> Complete: §10.1 ledger reaches complete
    Downloading --> Failed: give up (RETRY stays available)
    Failed --> Downloading: RETRY
    Failed --> [*]: delete

    Complete --> Bound: it is the catalog's latest → latest page shows it
    Bound --> Archived: a newer latest is published and downloaded
    Archived --> Bound: the newer one is deleted, or catalog rolls back
    Bound --> Embedded: delete — the page falls back to the baseline (R-20)
    Embedded --> Bound: any complete journey is downloaded again
    Archived --> Downloading: UPDATE (bytes/sha changed)

    Complete --> [*]: delete (long-press)
    Archived --> [*]: delete (long-press)
```

Two things to read off it:

* **Archived is a role, not a state.** A journey is `Archived` exactly while it is `complete` and is
  not the `latest` the page is bound to. Nothing is copied, moved, or re-downloaded when a new one
  arrives — the row was always there; only the binding changes (R-20 resolution order: catalog
  `latest` if complete → newest complete → embedded baseline).
* **`Embedded` is the safety net.** Deleting the bound journey does not empty the page; it returns to
  the bundle's baseline, which is why the latest page is never blank — the failure we did hit was a
  *missing native surface* (`KNOWN-ISSUES` §22), not a missing file.

## D. Who owns each step

| step | owner | rules live in |
|---|---|---|
| package `meta.json`, hashes, catalog | `Scripts/journey_publish.py` | DESIGN §4.1–§4.2, PLAN phase 1 |
| upload to R2, private bucket, token check | `--upload` + Worker (phase 7) | DESIGN §12.1, T-7.1/T-7.2 |
| dev lane instead of Cloudflare | `Scripts/journey_dev_server.py --require-token` | `JOURNEY-STORE-ENVIRONMENTS.md` |
| catalog sync, ETag, merge | `custom/journey.lua sync()` → `catalog.merge` | DESIGN §5.3, §4.2 |
| record lifecycle (`available`…`stale`) | `custom/journey/fsm.lua`, `flow/download.lua` | DESIGN §10.1, DIAGRAMS #5 |
| index writes, self-heal, quarantine | `index_json.lua` | DESIGN §4.3, §5.4 |
| which file the latest page shows | `layers.source()` / `bind()` | DESIGN §6.4, DIAGRAMS #7 (R-20) |
| a page shown again gets its slots back | `native_dir.lua` (recreate on `didShow`) | `KNOWN-ISSUES` §22 |
| the viewer surface, and what is behind it | `viewer.lua` | `JOURNEY-STORE-UI.md` §4.0/§4.3/§4.4, `KNOWN-ISSUES` §19 |
| grid rows, states, paywall, delete | `journeyArchive.lua` | DESIGN §7, `JOURNEY-STORE-UI.md` §4.2 |

## E. Failure paths this trip actually has

* **No token** → 403 (R-50), the row returns to `failed`, `RETRY` is offered; nothing is written over
  a good file (`network.download` returns the error body as a string).
* **Killed mid-download** → `downloading` is never persisted; boot demotes it to `pending` (US-9), and
  v1 restarts that file from zero (no Range resume, `KNOWN-ISSUES` §18).
* **Publisher changes a file** → catalog `bytes`/`sha` differ → `stale` → `UPDATE`.
* **A newer latest is published but not downloaded** → the page keeps showing what it is bound to and
  raises `NEW JOURNEY READY`; the archive already lists the new row as `DOWNLOAD`.
