# Journey Store — diagrams

Companion to [`JOURNEY-STORE-REQUIREMENTS.md`](JOURNEY-STORE-REQUIREMENTS.md),
[`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md) and
[`JOURNEY-STORE-PLAN.md`](JOURNEY-STORE-PLAN.md).

Everything here is Mermaid so it renders on GitHub and diffs as text.

**Mermaid 12 compatibility, learned the hard way.** In `sequenceDiagram` the lexer ends a note or
message text at `<br/>`; the fragment after it is then parsed as a *statement*, which is why a
following `(` reports `Expecting NEWLINE, ',', '()' …`. Sequence diagrams here therefore use one
line per note, `·` or `,` as separators, and no `()`, `{}`, `;` or `"` in labels. `flowchart` and
`stateDiagram` labels are a different parser and do accept `<br/>` inside quotes. The ASCII sketch in
`DESIGN` §1 stays on purpose: it is the one that survives a terminal, a code review comment and a
paste into a chat. When a diagram and a table disagree, **the table wins** — tables are what the
requirements are checked against.

| # | diagram | answers |
| - | ------- | ------- |
| 1 | module map | who calls whom, and where the seams are (`§5.2`, `§9.7`) |
| 2 | deployment | what runs where, and which hop holds the credential (`§12.1`) |
| 3 | boot sequence | what happens before the first frame (`§5.3`) |
| 4 | entitlement → token → download | the provider-agnostic path (`§9.7`, `§11.4`) |
| 5 | download entry ledger | every legal transition, and where the index is written (`§10.1`) |
| 6 | entitlement state machine | Polar's states, including the ones users ask about (`§9.7`) |
| 7 | latest resolution | which file the latest page actually opens (`§6.3`, R-20) |
| 8 | archive tap routing | one tap, all branches (`§7.4`) |
| 9 | viewer lifecycle | why the native view is destroyed on rotation (`§8`) |
| 10 | failure classification | retry or give up (`§14`, R-15) |
| 11 | download procedure | the work as data: roles, retry, best effort (`§10.9`) |

**The whole trip — package → upload → sync → download → view → archive — is drawn in
[`JOURNEY-STORE-LIFECYCLE.md`](JOURNEY-STORE-LIFECYCLE.md)** (three diagrams: lanes, sequence, and a
journey's role over time). Diagrams 5 and 11 below remain the state machine it defers to.

Alternative representations of **5** and **6** — the same two flows drawn as BehaviorTree charts,
for the `RD-7` evaluation — live in
[`JOURNEY-STORE-OPTIONS.md`](JOURNEY-STORE-OPTIONS.md) §3. They are not the spec; the state
diagrams above are.

Render-check before handing this to anyone:

```bash
npx -y @mermaid-js/mermaid-cli -i docs/JOURNEY-STORE-DIAGRAMS.md -o /tmp/journey-diagrams.md
```

Each block is fenced separately, so one failure names its own diagram rather than blanking the
file.

---

## 1. Module map

```mermaid
classDiagram
    direction LR

    class Journey["custom.journey (façade)"] {
        +boot(opts)
        +ready() bool
        +provider() string
        +entitled() bool
        +entitlementState() string
        +list() rows
        +latest() Source
        +sync(opts)
        +purchase(opts)
        +restore(opts)
        +activate(key, opts)
        +download(id, opts)
        +cancel()
        +delete(id)
        +open(id, kind)
        +close()
        +on(event, fn)
    }

    class Paths["paths"] {
        +appSupport()
        +journeyDir(id)
        +tempFile(name)
        +mkdirp(dir)
    }
    class IndexJson["index_json"] {
        +load()
        +save()
        +reconcile()
        +recordFile(id, role)
    }
    class Catalog["catalog"] {
        +merge(server)
        +latestId()
        +newestComplete()
        +isStale(id)
    }
    class Remote["remote"] {
        +catalog(etag, cb)
        +file(spec)
    }
    class Downloader["downloader"] {
        +enqueue(id)
        +cancel()
        +resume()
    }
    class FSM["fsm (transition table)"] {
        +states
        +allowed
        +next(from, event)
    }
    class Entitlement["entitlement"] {
        +init()
        +entitled() bool
        +purchase(opts)
        +activate(key)
        +state() string
    }
    class Apple["providers.apple"]
    class Google["providers.google"]
    class Polar["providers.polar"]
    class Layers["layers"]
    class NativeDir["native_dir"]
    class ArchiveVM["archive (view model)"]
    class Stores["stores (nanostores)"] {
        +catalog
        +downloads
        +entitled
        +rows
        +progress
    }
    class Viewer["viewer"]
    class Format["format / locale"]
    class ArchiveUI["components.journeyArchive"]
    class LatestUI["components.journeyLatest"]
    class KwikClasses["components.kwik.layer_web / layer_video"]
    class AppSupport["APP_SUPPORT/"]
    class IapBadger["iap_badger"]
    class PolarApi["Polar license API"]

    ArchiveUI --> Journey
    ArchiveUI --> ArchiveVM
    ArchiveUI --> Stores
    Stores --> ArchiveVM
    Journey --> Stores
    LatestUI --> Journey
    LatestUI --> Layers

    Journey --> Paths
    Journey --> IndexJson
    Journey --> Catalog
    Journey --> Downloader
    Journey --> Entitlement
    Journey --> Viewer
    Journey --> Layers
    Journey --> Format

    Downloader --> Remote
    Downloader --> IndexJson
    Downloader --> Paths
    Downloader --> FSM

    Remote --> Catalog
    Catalog --> IndexJson

    Entitlement --> Apple
    Entitlement --> Google
    Entitlement --> Polar
    Apple --> IapBadger
    Google --> IapBadger
    Polar --> PolarApi

    Layers --> Catalog
    Layers --> NativeDir
    NativeDir --> KwikClasses
    NativeDir --> Format

    IndexJson --> AppSupport
    Downloader --> AppSupport
    Viewer --> AppSupport
```

Seams that the plan depends on:

* **only** `Entitlement` chooses a provider — nothing else knows whether the app was paid for
  through Apple, Google or Polar (R-51);
* **only** `NativeDir` touches plugin layer classes, and it must install before any page's class
  module is captured;
* `Downloader` is the only writer of `journeys/` through `IndexJson`, so "one writer" is structural,
  not a convention.

---

## 2. Deployment

```mermaid
flowchart LR
    subgraph pub["Publisher · dev box or CI"]
        P["Scripts/journey_publish.py"]
    end

    subgraph cf["Cloudflare"]
        R2[("R2 · journey-media<br/>private")]
        W["Worker · journey-api"]
        KV[("KV · web accounts<br/>RD-2 only")]
    end

    subgraph app["Solar2D app"]
        J["custom.journey"]
        UI1["journeyArchive"]
        UI2["journeyLatest"]
        AS[("APP_SUPPORT<br/>index.json + journeys/")]
    end

    subgraph stores["purchase providers"]
        AP["Apple StoreKit"]
        GP["Google Play"]
        PO["Polar"]
    end

    P -- "media, no-clobber" --> R2
    P -- "catalog.json, replace" --> R2
    W -- "binding env.BUCKET<br/>no key exists" --> R2
    W -.->|sessions, RD-2| KV

    J -- "GET /v1/catalog" --> W
    J -- "GET media + token" --> W
    J -- "POST /v1/entitlement/PROVIDER" --> W

    W -- "JWS chain" --> AP
    W -- "purchases.products.get" --> GP
    W -- "license-keys/validate" --> PO

    UI1 --> J
    UI2 --> J
    J --> AS
```

The only arrow that carries a secret is the publisher's, and it points **at** Cloudflare from
outside the app (`DESIGN` §12.1). The Worker→R2 hop is a binding; the app→Worker hop carries a
short-lived token at most.

---

## 3. Boot sequence

```mermaid
sequenceDiagram
    autonumber
    participant Main as main.lua
    participant J as custom.journey
    participant IDX as index_json
    participant FS as APP_SUPPORT
    participant ST as entitlement
    participant DL as downloader
    participant W as Worker

    Main->>J: boot with book, page, debug
    J->>FS: mkdir journeys/
    J->>IDX: load index

    alt index.json missing or unparsable
        IDX->>FS: rename to index.json.bad
        IDX->>FS: scan journeys/*/meta.json
        IDX-->>J: rebuilt index, adopted folders
    else index.json present
        IDX->>IDX: schemaVersion guard
    end

    J->>IDX: reconcile folders with entries
    Note over IDX: adopting a folder and demoting a missing file both happen here, R-5

    J->>ST: init provider
    ST-->>J: entitled, provider, state
    J->>DL: resume queue
    Note over DL: any entry left downloading becomes pending on boot, US-9

    J->>J: timer 0 then sync
    J->>W: GET /v1/catalog with If-None-Match
    W-->>J: 200 catalog or 304 not modified
    J->>IDX: save index
```

Nothing here may fail the app: every step is `pcall`-guarded and reports through one
`[journey] boot …` log line.

---

## 4. Entitlement → token → download

```mermaid
sequenceDiagram
    autonumber
    actor U as Reader
    participant UI as journeyArchive
    participant E as entitlement
    participant P as provider
    participant W as Worker
    participant R2 as R2
    participant D as downloader
    participant FS as APP_SUPPORT

    U->>UI: tap UNLOCK
    UI->>E: purchase or activate key

    alt apple / google
        E->>P: call iap.purchase for product
        P-->>E: transaction proof, JWS or purchaseToken
        Note over E: onPurchase grants the item and onRefund revokes it, R-48
    else polar
        E->>P: activate then validate the license key
        P-->>E: activation_id, validity
        Note over E: the activation file is HMAC bound to deviceID, R-53
    end

    E->>W: POST /v1/entitlement/PROVIDER with proof
    W->>P: server-side verification
    P-->>W: valid
    W-->>E: token, expiry at most 1h, scoped to journey ids
    E-->>UI: entitled, state

    U->>UI: tap GET
    UI->>D: download id
    D->>R2: GET media with token and Range bytes=N-
    R2-->>D: 200 or 206, streamed to disk
    D->>FS: stage, verify, rename
    D->>FS: index record after every file
    D-->>UI: progress then complete
```

The media request never carries a provider proof, and `/v1/entitlement/*` never carries a file
path: that separation is what makes the provider swap a one-file change (`AD-13`).

---

## 5. Download entry ledger (the state machine the UI reads)

```mermaid
stateDiagram-v2
    [*] --> available

    available --> downloading: download(id)
    available --> pending: queued (waiting behind another journey)
    available --> [*]: delete(id)
    downloading --> verifying: file received
    downloading --> pending: cancel / suspend / process killed
    downloading --> failed: network · timeout · 403

    verifying --> complete: bytes ok, sha256 ok when ≤ 32 MB
    verifying --> retrying: short read · 5xx · timeout
    verifying --> failed: 4xx · digest mismatch · no space

    retrying --> downloading: attempt < maxRetries
    retrying --> failed: attempts exhausted

    pending --> downloading: user retry
    pending --> available: drop (queue cleared)
    pending --> [*]: delete(id)
    failed --> downloading: user retry
    failed --> available: publisher fixed it (catalog changed)
    failed --> [*]: delete(id)

    complete --> stale: catalog bytes/sha differ
    stale --> downloading: UPDATE
    complete --> [*]: delete(id)
    stale --> [*]: delete(id)

    note right of verifying
        commit is os.rename of the staged file into journeys/id/
        index record written after every file, R-10
    end note
    note right of pending
        downloading is never persisted across a process death
        it is demoted on boot, US-9
    end note
    note left of available
        this is the LEDGER, not the driver
        the work itself is diagram 11
    end note
```

---

## 6. Entitlement state machine (Polar)

```mermaid
stateDiagram-v2
    state "no activation" as NO_ACTIVATION
    state "validating" as VALIDATING
    state "granted" as GRANTED
    state "offline grace" as OFFLINE_GRACE
    state "no network" as NO_NETWORK
    state "revoked" as REVOKED
    state "expired" as EXPIRED
    state "usage exceeded" as USAGE_EXCEEDED
    state "server error" as SERVER_ERROR

    [*] --> NO_ACTIVATION

    NO_ACTIVATION --> VALIDATING: activate(key) or check()
    VALIDATING --> GRANTED: 200 valid
    VALIDATING --> REVOKED: refunded · deactivated
    VALIDATING --> EXPIRED: license expired
    VALIDATING --> USAGE_EXCEEDED: activation cap reached
    VALIDATING --> SERVER_ERROR: 5xx · malformed body
    VALIDATING --> NO_NETWORK: transport error

    GRANTED --> OFFLINE_GRACE: validate fails, within graceDays
    OFFLINE_GRACE --> GRANTED: validate ok
    OFFLINE_GRACE --> NO_NETWORK: grace exhausted
    NO_NETWORK --> VALIDATING: retry

    GRANTED --> NO_ACTIVATION: deactivate this device
    REVOKED --> NO_ACTIVATION: new key

    note right of GRANTED
        only GRANTED and OFFLINE_GRACE answer entitled true, R-52
    end note
```

Store providers (Apple/Google) collapse this to `GRANTED | locked`: the store owns those states,
and `iap_badger`'s inventory is the local cache.

---

## 7. Latest resolution

```mermaid
flowchart TD
    A["page build · latest.lua prelude"] --> B{"catalog.latest is complete on disk?"}
    B -- yes --> C["source = downloaded · catalog.latest"]
    B -- no --> D{"any entry complete?"}
    D -- yes --> E["source = downloaded · newest complete"]
    D -- no --> F["source = embedded baseline"]

    C --> G["layers.bind · baseDir = ApplicationSupport<br/>dirPrefix = journeys/ID/"]
    E --> G
    F --> H["exporter props untouched · ResourceDirectory"]

    G --> I{"config.sourceMode"}
    I -- layers --> J["wrap layer_web / layer_video per layer"]
    I -- page --> K["flip Application.get().props<br/>restore in didShow"]

    H --> L["render"]
    J --> L
    K --> L

    G --> M["log: latest source=downloaded"]
    F --> N["log: latest source=embedded"]
```

Step 2 (newest complete) exists so that deleting the newest journey does not look like the app
went backwards in time.

---

## 8. Archive tap routing

```mermaid
flowchart TD
    T["tap card"] --> L{"entitled() or free?"}
    L -- no --> PW["paywall · price · purchase · restore"]
    PW --> L2["on success: repaint rows, no restart"]
    L -- yes --> S{"entry.status"}

    S -- complete --> V["viewer.open(id, html)"]
    S -- stale --> U["confirm UPDATE"] --> DL
    S -- available --> C{"bytes over 20 MB?"}
    C -- yes --> CF["confirm data use"] --> DL
    C -- no --> DL["downloader.enqueue(id)"]
    S -- downloading --> X["confirm cancel"]
    S -- retrying --> R["retry now"]
    S -- failed --> R
    S -- pending --> Q["toast · one at a time"]

    V --> K{"lastKind"}
    K -- html --> W1["web view from APP_SUPPORT"]
    K -- video --> W2["native video + play"]

    subgraph row_gestures["row gestures"]
        LG["long-press complete/stale"] --> D["delete with confirm"]
    end
```

---

## 9. Viewer lifecycle

```mermaid
sequenceDiagram
    autonumber
    actor U as Reader
    participant UI as journeyArchive
    participant V as viewer
    participant N as native surface
    participant FS as APP_SUPPORT

    U->>UI: tap PLAY
    UI->>V: open entry as html
    V->>V: close any previous surface
    V->>N: native.newWebView at FINAL geometry
    V->>N: request journeys/ID/journey.html from ApplicationSupport
    V->>UI: chips CLOSE, STORY, VIDEO inside the 34 px strip
    Note over N: native views sit above all Corona content, so chips live only in the strip, C-1 and C-2

    U->>V: tap VIDEO
    V->>N: remove the surface
    V->>FS: load journeys/ID/journey.mp4
    V->>N: native.newVideo at FINAL geometry, then play

    U->>V: rotate device
    V->>N: remove the surface
    V->>V: recompute rect, 150 ms debounce
    V->>N: recreate surface, restore playback position
    Note over V: geometry cannot change after create, so a rebuild is a destroy plus a create

    U->>V: tap CLOSE
    V->>N: remove the surface
    V->>UI: remove chips, restore list
```

---

## 10. Failure classification

```mermaid
flowchart TD
    F["file failed"] --> K{"failure kind"}

    K -- "http 4xx" --> P1["permanent · unavailable<br/>publisher must fix"]
    K -- "digest mismatch" --> P2["permanent · corrupt<br/>delete staged file"]
    K -- "io / no space" --> P3["blocked until space<br/>distinct message (R-18)"]

    K -- "5xx · timeout · short read" --> R{"attempts below maxRetries?"}
    R -- yes --> B["retry after retryDelays[n]<br/>2s · 6s · 15s"]
    B --> F
    R -- no --> P4["failed · manual RETRY"]

    P1 --> IDX["index: failed + lastError"]
    P2 --> IDX
    P3 --> IDX
    P4 --> IDX
    B --> LOG["log: result=retry"]
    IDX --> LOG2["log: dl id role status bytes/bytes result=fail"]
```

One rule the diagram makes obvious: **a retry never re-enters `verifying` with a partially written
file** — the staged file is per attempt, and only verified bytes are ever renamed into
`journeys/ID/`.

---

## 11. Download procedure — the tree (ledger in diagram 5)

`DESIGN` §10.9. Diagram 5 records **what the entry is**; this records **what to do next**. They are
two views of one run: every action here writes a ledger transition there.

```mermaid
flowchart TD
    classDef ctrl fill:#1f2937,stroke:#374151,color:#e5e7eb
    classDef cond fill:#0f766e,stroke:#134e4a,color:#ecfdf5
    classDef act fill:#7c2d12,stroke:#9a3412,color:#fff7ed
    classDef deco fill:#4c1d95,stroke:#5b21b6,color:#f5f3ff

    R["FALLBACK: run download"]
    R --> D0["SEQUENCE: already done"]
    D0 --> C0["CONDITION: entry complete?"]
    D0 --> X0["ACTION: done"]

    R --> RT["DECORATOR: RETRY x3 · 2s · 6s · 15s"]
    RT --> SQ["SEQUENCE: make complete"]

    SQ --> C1["CONDITION: entitled or free?"]
    SQ --> C2["CONDITION: network reachable?"]
    SQ --> FR["FOR EACH ROLE: meta, html, mp4"]

    FR --> F1["ACTION: fetch from offset (RUNNING)"]
    FR --> V1["CONDITION: bytes match?"]
    FR --> V2["CONDITION: sha256 ok when 32 MB or less?"]
    FR --> CM["ACTION: commit and record"]

    SQ --> BE["DECORATOR: BEST EFFORT"]
    BE --> TH["FOR EACH ROLE: thumb"]
    TH --> TH1["ACTION: fetch"]
    TH --> TH2["ACTION: commit if present"]

    SQ --> MC["ACTION: mark complete"]

    WD["WATCHDOG: 120s mp4 · 30s others"]
    WD -.->|timeout fact, one re-tick| F1

    class R,D0,SQ,FR,TH ctrl
    class RT,BE,WD deco
    class C0,C1,C2,V1,V2 cond
    class X0,F1,CM,TH1,TH2,MC act
```

Ticks are events only — `network.download` completion, a retry timer, boot/resume (`DESIGN` §10.9).
No `enterFrame`, so the watchdog is what turns a silent stall into a retry.
