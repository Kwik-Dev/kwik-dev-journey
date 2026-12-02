# Journey Store — the content lifecycle, end to end

**What this is.** One trip through the product: a journey is packaged and uploaded, the app learns about
it, downloads it as the latest, plays it, closes it, and — when a newer journey is published — the
previous one becomes an archive row. Four diagrams — publish, device, conversation, role over time — then a table saying which
document owns each step's rules.

**What this is not.** The per-file download state machine. That is
[`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md) §10.1 and
[`JOURNEY-STORE-DIAGRAMS.md`](JOURNEY-STORE-DIAGRAMS.md) #5, and `custom/journey/fsm.lua` is
doc-parity tested against the picture. This document shows where that machine sits in the larger
trip; if the two ever disagree about a download transition, diagram 5 wins.

Pictures: `docs/img/journey-store-lifecycle-{a,b,c,d}.png`, rendered from the blocks below with

```bash
npx -y @mermaid-js/mermaid-cli -i <block>.mmd -o /tmp/<x>.png -b white -s 2
# A and B only: 70% of the rendered pixels
python3 -c "from PIL import Image; im=Image.open('/tmp/<x>.png'); \
  im.resize((int(im.width*0.7), int(im.height*0.7)), Image.LANCZOS).save('docs/img/journey-store-lifecycle-<x>.png')"
```

The blocks are the source; the PNGs are a fallback for renderers that do not draw Mermaid. Three
settings are load-bearing for legibility and are in each block: `wrappingWidth` (Mermaid's default 200
makes a narrow column of tall nodes), `fontSize` (A and B carry long labels and run at 15px with
`wrappingWidth: 420`; the sequence and state diagrams run at 20px), and direction. The PNGs for A
and B are additionally resampled to 70% of their rendered pixels (see the render line below), because
at full size those two read as oversized next to the prose. Do not go back to a
left-to-right layout for A and B — at this node count it produces a strip 3600 px wide and 400 px
tall, which is unreadable once a viewer fits it to the column.

GitHub renders these blocks itself, so a reader there never sees the PNG.

---

## A. Publish and upload — author machine to server

![publish and upload](img/journey-store-lifecycle-a.png)

```mermaid
%%{init: {"flowchart": {"wrappingWidth": 420}, "themeVariables": {"fontSize": "12px"}}}%%
flowchart TB
    P1["journey.html · journey.mp4 · thumb.jpg"] --> P2["journey_publish.py --src<br/>probe the mp4 · sha256 · write meta.json"]
    P2 --> P3["out/v1/<br/>journeys/[id]/ · catalog.json<br/>latest + bytes + sha256 per file"]
    P3 --> P4{"--upload (phase 7)"}
    P4 -->|"upload"| S1["private bucket<br/>no public URL — R-50"]
    S1 --> S2["Worker<br/>/v1/catalog public · media needs a token"]
```

The publisher writes a self-contained tree: one folder per journey with `meta.json`,
`journey.html`, `journey.mp4`, plus a `catalog.json` that names the `latest` and carries each file's
size and digest. The server is two different trust levels: the catalog is public and cacheable, the
media is private and fails closed without a token (R-50).

## B. The device — sync, download, bind, view, archive

![device: sync, download, bind, view, archive](img/journey-store-lifecycle-b.png)

```mermaid
%%{init: {"flowchart": {"wrappingWidth": 420}, "themeVariables": {"fontSize": "12px"}}}%%
flowchart TB
    D1["boot → sync()<br/>conditional GET, ETag"] --> D2["catalog merged into index.json<br/>every listed entry = available"]
    D2 -->|"entitled / free"| D3["download(id)<br/>§10.1 ledger: queued → downloading → verifying"]
    D2 -->|"not entitled"| D4["paywall<br/>one purchase unlocks all"]
    D4 --> D3
    D3 -->|"rename + index write"| D5["complete<br/>journeys/[id]/"]
    D5 --> D6["latest page binds the file<br/>layers.bind() — R-20"]
    D6 --> D7["viewer.open(id)<br/>STORY ↔ VIDEO, park not destroy"]
    D7 -->|"CLOSE chip, or leaving the page"| D8["surface destroyed<br/>page chrome back"]
    D2 -.- D9["archive grid row<br/>DOWNLOAD / OPEN / UPDATE"]
    D5 -.- D9
```

Two ways in (catalog, media) and one record store behind everything the app shows. The dashed edges
are the archive's point of view: a row exists as soon as the catalog lists the journey, and it becomes
`OPEN` only once the record is `complete`.

## C. The same trip as a conversation

![the same trip as a sequence](img/journey-store-lifecycle-c.png)

```mermaid
%%{init: {"themeVariables": {"fontSize": "20px"}}}%%
sequenceDiagram
    autonumber
    participant Pub as Publisher
    participant Srv as R2 + Worker
    participant App as App (boot / sync)
    participant Page as latest page
    participant View as viewer
    participant Arc as archive grid

    Pub->>Srv: journey_publish.py --src … --upload
    Note over Srv: journeys/[id]/{meta,html,mp4}<br/>catalog.json {latest, journeys[]}

    App->>Srv: GET /v1/catalog (If-None-Match)
    Srv-->>App: 200 catalog, or 304 not modified
    App->>App: merge → index.json, entry = available
    App->>Srv: thumbs (best effort, public, R-54)

    Note over App: latest is advertised, nothing is downloaded yet
    App->>Srv: download(latest) — meta → html → mp4, each with a token
    Srv-->>App: bytes (403 without a token)
    App->>App: stage → verify → rename → index write
    Note over App: record = complete

    Page->>App: layers.source() → downloaded [id]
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

## D. What a single journey is, over time

![a journey's role over time](img/journey-store-lifecycle-d.png)

The state machine in diagram 5 tracks **files**. This one tracks **the journey's role in the UI**,
which is what actually changes when a newer one is published.

```mermaid
%%{init: {"themeVariables": {"fontSize": "20px"}}}%%
stateDiagram-v2
    direction TB
    [*] --> Advertised: appears in catalog.json

    Advertised --> Locked: not entitled
    Advertised --> Downloading: entitled (or free)
    Locked --> Downloading: paywall → purchase → download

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

---

## E. Who owns each step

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

## F. Failure paths this trip actually has

* **No token** → 403 (R-50), the row returns to `failed`, `RETRY` is offered; nothing is written over
  a good file (`network.download` returns the error body as a string).
* **Killed mid-download** → `downloading` is never persisted; boot demotes it to `pending` (US-9), and
  v1 restarts that file from zero (no Range resume, `KNOWN-ISSUES` §18).
* **Publisher changes a file** → catalog `bytes`/`sha` differ → `stale` → `UPDATE`.
* **A newer latest is published but not downloaded** → the page keeps showing what it is bound to and
  raises `NEW JOURNEY READY`; the archive already lists the new row as `DOWNLOAD`.
