# Journey Store — evaluation backlog: BehaviorTree, nanostores

Status: **not v1.** Nothing here is a commitment; each item has a trigger and a pass/fail spike, and
the v1 spec must not silently depend on either.

Read with [`JOURNEY-STORE-DESIGN.md`](JOURNEY-STORE-DESIGN.md) §5.4 (index + event discipline),
§7.2 (archive view model) and §10.8 (the download FSM). The relevant roadmap ids are `RD-6`
(nanostores) and `RD-7` (BehaviorTree) in [`JOURNEY-STORE-PLAN.md`](JOURNEY-STORE-PLAN.md).

Provenance, measured on this machine:

| | nanostores | BehaviorTree |
| - | ---------- | ------------ |
| path | `Solar2D/lua_modules/nanostores/` | `~/GitHub/kwik5-sample-books/Solar2D/App/BTree_proto/` |
| size | 2 640 lines (2 201 of them a TS→Lua runtime bundle) | 1 224 lines per copy of `btree.lua`, **two identical copies** |
| origin | TypeScriptToLua port of `nanostores` (MIT, Chris Griffing, v0.0.6, rockspec `nanostores_lua`) | TypeScriptToLua output, prototype inside a *sample books* repo (repo is MIT, Kwiksher 2022) |
| committed here? | **no** — `.gitignore` contains `/Solar2D/lua_modules` | no (different repo) |
| packaged? | yes, `luarocks install nanostores_lua` | no module, no version, no tests, no install path |
| already used by | the Kwik plugin itself (`nanostores` and `nanostores/lib` are on `package.path`) | nothing in this project |

---

## 1. nanostores — a state *projection* layer

### What it gives

```lua
local ns      = require("nanostores")
local value   = ns.getValue(store)
local unbind  = store:listen(function(_, v) … end)   -- no initial call
local unbind2 = store:subscribe(function(_, v) … end) -- initial call, then changes
store:set(v)
local derived = ns.createDerived({a, b}, function(av, bv) … end)
local map     = ns.createMap()   -- per-key stores, good for `downloads[id]`
```

### Where it would fit

| candidate | verdict | why |
| --------- | ------- | --- |
| `journey.on("download"/"catalog"/"entitlement", fn)` fan-out (`DESIGN` §5.1) | **replace** | a store listener is the same idea with derived composition and a returned `unbind`; today every consumer re-derives "is this row complete?" by hand |
| `journey.list()` recomputing rows on every event (`§7.2`) | **replace — adopted for `§7.3`** | `rows = createDerived({catalog, downloads, entitled}, …)` is exactly the pure derivation already specified; the editor already feeds its tables this way (`groupTable.lua:197`) |
| per-entry download progress | **replace** | `progress$ = createMap()` keyed by id; the card subscribes to one key instead of diffing a whole table |
| the download FSM (`§10.8`) | **keep out** | stores are a projection of state, not the state. `index.json` + the FSM remain the truth; if a store ever disagrees with the index, the index wins |
| persistence (`index.json`) | **keep out** | stores are in-memory only; persisting through a subscription would put a disk write on every progress tick |

The layering, if it is adopted:

```mermaid
flowchart TD
    PROV["provider proof: Apple, Google, Polar"] --> ENT["entitlement state"]
    NET["catalog + file downloads"] --> FSM["download FSM (truth)"]
    FSM --> IDX[("index.json (truth, persisted)")]
    ENT --> IDX
    IDX --> ST["stores: catalog, downloads, entitled"]
    ST --> DER["derived: rows, progress, latest"]
    DER --> UI["journeyArchive, journeyLatest, viewer"]
    UI -- "user intent" --> FSM
```

Nothing in that picture changes the FSM, the schema, or the API: it only replaces the *glue*
between the index and the widgets. That is what makes it evaluable late.

### Verified risks (read before adopting)

1. **`setTimeout` is missing — and it is on the `getValue` path, not just teardown.**
   `lib/create-store.lua:43` and `lib/create-map.lua:67` call a global `setTimeout(...)` when the
   last listener unsubscribes, and `lib/lualib_bundle.lua` does **not** define it (no definition in
   the package, the plugin, or this project). Worse, `lib/get-value.lua` reads an inactive store by
   *subscribing and immediately unbinding* — so `getValue` itself hits the same path, and
   `createDerived` calls `getValue` on every source before registering listeners. The **first**
   recompute of a derived store therefore fails with
   `attempt to call a nil value (global 'setTimeout')` unless a shim exists. The editor never
   notices because it holds its subscriptions for the life of the process and reads values through
   `harness.UI.editor.*Store` while they are active.
   Fix is small (`timer.performWithDelay`), but it is mandatory — see `DESIGN` §7.3.
2. **`lua_modules/` is gitignored.** The library arrives from the template installer /
   `update_kwik.sh`. A clean clone or a different template and `require("nanostores")` fails. If we
   adopt it, vendor it under `custom/journey/vendor/nanostores/` (MIT, ~440 lines without the
   bundle) or assert at boot with a readable error.
3. **Reference semantics.** `store:set(t)` notifies on assignment; mutating `t` afterwards notifies
   nobody. Every update must build a new table (or use `ns.update`/`updateKey`). Silent stale UI is
   the failure mode, and it looks like a rendering bug.
4. **Cleanup is manual.** Every `listen` returns an `unbind`; `didHide`/`destroy` must call it or the
   archive page leaks listeners across page switches — the same class of bug as the duplicate
   `pageLayout` listener.
5. **`effect()` uses the bundle's Promise machinery** (14 `__TS__Promise` sites). We do not need it;
   do not adopt it casually, the coroutine plumbing is untested in Solar2D.

### Spike S-O-1 (0.5–1 day, before phase 5)

Port the *existing* view model to stores, without changing anything else:

* `catalog$`, `downloads$` (map by id), `entitled$`; `rows$ = createDerived(...)` reproducing
  `journey.list()` field for field;
* the archive component subscribes in `didShow`, unbinds in `didHide`;
* the `setTimeout` shim lives in `custom/journey/vendor/setTimeout.lua` and is loaded before
  `nanostores`.

**Pass**: rows match the current output for the 8 fixture states; no error on unsubscribe; after
five page switches the listener count is back to baseline (assert with a counter shim); one
`store:set` repaints exactly one card.

**Fail conditions that are *expected*, not bugs**: a table mutated in place does not repaint — that
is a design constraint to write down, not to work around.

**Decision rule**: adopt only if it deletes more code than it adds. Concretely: the archive
component plus `archive.lua` today are ~350 lines of derive-and-repaint; if the store version is
not clearly smaller and clearly leak-free, keep the explicit `journey.on` + `list()` — it is 60
lines and has no dependency at all.

---

## 2. BehaviorTree — a *policy* layer, not a state machine

### What it gives

`btree.lua` (identical copies at `BTree_proto/btree.lua` and `BTree_proto/test_loop/btree.lua`)
implements the classic model: node types `fallback`, `sequence`, `parallel`, `action`,
`condition`, and statuses `FAILED` / `SUCCESS` / `RUNNING`, ticked from a loop. The prototype ships
worked examples — `proto_linear/` (forest/cabin: models, controllers, views), `test/` (Pac-Man with
`packman.tree`, `CONDITION_ARCHITECTURE.md`, `INTENT_SYSTEM.md`), `test_loop/`, plus `.tree` /
`btrees.json_` data and an in-app tree viewer (`selectorsView/Tree/Commands`).

### Where it would fit

| candidate | verdict | why |
| --------- | ------- | --- |
| the download FSM (`§10.8`) | **yes, as the procedure** — adopted, §3 | an 8-state table with 12 edges is smaller, inspectable and testable. A BT hides the same table behind tick order, and its `RUNNING` status wants a per-frame loop this app does not have |
| one journey's download with retry/backoff | **no** | already a table (`§10.5`, `§14`); a tree would duplicate it |
| **guided multi-journey flow**: "unlock → fetch everything → pause for cellular consent → stop on low space → resume later → open the newest" | **maybe, the real use case** | branching on user consent, space and network, with memory of where it stopped, is exactly what a tree expresses better than nested `if`s |
| first-run onboarding / paywall negotiation with fallbacks (restore → help → retry) | **maybe** | small today; if it grows past ~5 branches this becomes attractive |
| the Polar entitlement states (`§9.7`) | **no** — drawn in §3 | they arrive from Polar's server; a local tree duplicates a remote machine |
| publisher pipeline (`Scripts/journey_publish.py`) | **no** | Python, linear steps, already gated |

If it is ever adopted, the rule is the same as with stores: **the tree is policy, the FSM is truth.**
A tree action may only emit FSM events (`download`, `cancel`, `retry`); it may never write entry
state directly, and it must not tick from `enterFrame`.

### Risks

1. **Two identical 1 224-line generated files** in the prototype — pick one, or neither. Duplication
   inside a sample repo is a signal about how much it is maintained.
2. **Generated from TypeScript** with an inline runtime; there is no rockspec, no version, no test
   suite, and its `main.lua` is a *tree editor*, not a library entry point.
3. **`.tree` / `btrees.json_` are prototype formats** with an in-app editor. Treating them as a
   supported authoring format is a product decision, not a dependency decision.
4. **Tick model.** A BT wants to be ticked; this app has no game loop and must not add an
   `enterFrame` listener for a download flow (`N-3`). Any adoption is event-driven ticking only.
5. **Two control layers.** FSM + tree is one more thing to explain to whoever debugs a stuck
   download. If a tree exists, the FSM transitions must still be the only persisted state.

### Spike S-O-2 (1 day, **only if** the guided flow is approved)

Write the tree as data for one concrete flow: 3 journeys, a cellular confirm, one injected failure.
No UI: actions print and emit FSM events.

**Pass**: the flow is readable in under 60 lines of tree data, survives "app suspended mid-flow"
(driven by a scripted event, not a real suspend), and every action is idempotent.

**Fail**: if reproducing the retry table takes more tree than table, stop — that is the answer.
§3 does that drawing in advance for the two v1 machines, so the spike only has to answer the part §3
cannot: whether a *multi-journey* policy is readable.

---

## 3. The two v1 state machines, expressed as trees

These charts exist so the choice is made by looking, not by arguing. Each models exactly the flow
specified in `DESIGN` §10.8/§10.9 and §9.7.

**Outcome (2026-12-01):** the *download* tree is **adopted** as the procedure — `DESIGN` §10.9, with
the transition table kept as the persisted ledger. The *entitlement* tree is **rejected**: Polar is
the machine. `RD-7` therefore no longer asks whether to use a tree for downloads; it asks whether to
extend one to a guided multi-journey flow.

How to read them (`btree.lua` in `BTree_PROTO`, statuses `SUCCESS` / `FAILED` / `RUNNING`):

| node | meaning | drawn as |
| ---- | ------- | -------- |
| `SEQUENCE` | succeeds when **all** children succeed; fails on the first failure | dark box |
| `FALLBACK` | succeeds when **any** child succeeds, tried left to right | dark box |
| `DECORATOR` | wraps one child and changes its result (retry, repeat, invert, timeout) | violet box |
| `CONDITION` | answers a question, never mutates | teal box |
| `ACTION` | does the work, may return `RUNNING` across ticks | orange box |

```mermaid
flowchart TD
    classDef ctrl fill:#1f2937,stroke:#374151,color:#e5e7eb
    classDef cond fill:#0f766e,stroke:#134e4a,color:#ecfdf5
    classDef act fill:#7c2d12,stroke:#9a3412,color:#fff7ed
    classDef deco fill:#4c1d95,stroke:#5b21b6,color:#f5f3ff

    R["FALLBACK: ensure downloaded"]
    A1["SEQUENCE: already done"] --> C1["CONDITION: entry complete?"]
    A1 --> X1["ACTION: return SUCCESS"]
    R --> A1

    D1["DECORATOR: retry x3 with backoff"] --> B1["SEQUENCE: make it complete"]
    R --> D1

    B1 --> C2["CONDITION: entitled or free?"]
    B1 --> C3["CONDITION: network reachable?"]
    B1 --> M1["SEQUENCE: fetch meta"]
    B1 --> H1["SEQUENCE: fetch html"]
    B1 --> P1["SEQUENCE: fetch mp4 when present"]
    B1 --> T1["SEQUENCE: fetch thumb, best effort"]
    B1 --> Z1["ACTION: mark complete and save index"]

    M1 --> M2["ACTION: fetch role from offset"]
    M1 --> M3["CONDITION: bytes match?"]
    M1 --> M4["ACTION: commit rename into journeys/id"]

    H1 --> H2["ACTION: fetch role from offset"]
    H1 --> H3["CONDITION: bytes and sha256 match?"]
    H1 --> H4["ACTION: commit rename into journeys/id"]

    P1 --> P2["ACTION: fetch role from offset"]
    P1 --> P3["CONDITION: bytes match?"]
    P1 --> P4["ACTION: commit rename into journeys/id"]

    T1 --> T2["ACTION: fetch best effort"]
    T1 --> T3["ACTION: commit if present"]

    class R,A1,B1,M1,H1,P1,T1 ctrl
    class D1 deco
    class C1,C2,C3,M3,H3,P3 cond
    class X1,Z1,M2,M4,H2,H4,P2,P4,T2,T3 act
```

```mermaid
flowchart TD
    classDef ctrl fill:#1f2937,stroke:#374151,color:#e5e7eb
    classDef cond fill:#0f766e,stroke:#134e4a,color:#ecfdf5
    classDef act fill:#7c2d12,stroke:#9a3412,color:#fff7ed
    classDef deco fill:#4c1d95,stroke:#5b21b6,color:#f5f3ff

    R["FALLBACK: ensure entitled"]
    R --> G1["SEQUENCE: already granted"]

    G1 --> C1["CONDITION: state is GRANTED or OFFLINE_GRACE?"]
    G1 --> W1["ACTION: mint media token when stale"]
    G1 --> OK1["ACTION: return SUCCESS"]

    R --> A1["SEQUENCE: activate with stored key"]
    A1 --> K1["CONDITION: activation record present?"]
    A1 --> V1["ACTION: POST license-keys validate"]
    A1 --> C2["CONDITION: 200 valid?"]
    A1 --> P1["ACTION: persist activation and token"]

    R --> F1["FALLBACK: recover"]
    F1 --> B1["SEQUENCE: offline grace"]

    B1 --> C3["CONDITION: last validation within graceDays?"]
    B1 --> X1["ACTION: state OFFLINE_GRACE, allow"]

    F1 --> N1["SEQUENCE: ask the reader"]

    N1 --> U1["ACTION: prompt for license key"]
    N1 --> V2["ACTION: POST activate with key and deviceID"]
    N1 --> C4["CONDITION: 200 with activation id?"]
    N1 --> P2["ACTION: persist activation, mint token"]

    F1 --> R2["DECORATOR: map provider state"]
    R2 --> Z1["ACTION: REVOKED, EXPIRED, USAGE_EXCEEDED to locked with reason"]

    class R,G1,A1,F1,B1,N1 ctrl
    class R2 deco
    class C1,C2,C3,C4 cond
    class W1,OK1,V1,P1,X1,U1,V2,P2,Z1 act
```

### What the comparison shows

| | ledger: table (`DESIGN` §10.8) | procedure: tree (`§10.9`) |
| --- | --- | --- |
| size | 8 states, 12 edges, ~25 lines of Lua | ~22 control/leaf nodes for download, ~18 for entitlement |
| loops | "for each role" is a `for`, no node needed | needs a `REPEAT` decorator or the tree is unrolled per role (as drawn) |
| retry | one row of `retryDelays` | a `DECORATOR` — genuinely nicer to read |
| `RUNNING` | not needed; progress is an event | required for every `ACTION` that awaits a download, which is where a tick loop creeps in |
| resume after suspension | boot demotes `downloading` to `pending`, done | each `RUNNING` action must become re-entrant or the tree restarts at the root |
| debugging a stuck entry | read the entry's state + last error | walk the tree and find which node returned `RUNNING` |
| testability | pure `next(from, event)` table | needs a world mock, a tick driver, and trees as data |
| entitlement | a *mapping* (provider states arrive from Polar) | models a state machine that already lives on Polar's server |

Correction to an earlier draft of this section: a tree does **not** require `enterFrame`. A tick is
an event — a download callback, a retry timer, a boot/resume — so `N-3` is not violated. What a tree
does need is a **watchdog**, because a stalled `RUNNING` node is silent; that is 15 lines and it is
now specified (`§10.9`).

With that settled, the download flow is the one place a tree reads better: retry and best-effort
thumbnails are naturally decorator-shaped, and role order becomes data. The table earns its keep as
the *ledger* — what the entry is, what is legal next, what support greps — not as the driver.

The entitlement flow is the clearer negative: Polar *is* the state machine. Drawing it as a tree
duplicates a remote authority locally, and the v1 answer (`GRANTED`/`OFFLINE_GRACE` → entitled,
everything else → not) is a five-line mapping, not a machine.

---

## 4. Content protection (`RD-9`): is BinaryArchive a fit?

Candidate: [`siudesu/BinaryArchive`](https://github.com/siudesu/BinaryArchive) — read at commit
`6d62d04`. It is a genuine Solar2D module: MIT, one 1 013-line Lua file, an archive container with a
signature header, and **optional AES-256-CBC** through `plugin.openssl`. Wrappers create
`display.*` / `graphics.*` objects from archived images via the **Bytemap** plugin
(`com.xibalbastudios`). Neither plugin is declared in `build.settings` today, and neither is
installed in the Simulator.

### What it actually does, measured from the source

| fact | consequence |
| ---- | ----------- |
| key is passed by the app: `bin.new{key=…}` / `bin.load{key=…}`; it is kept in memory, not in the archive header | the same key ships in every copy of the app — this is obfuscation, not a boundary |
| images can be read **without extraction** (Bytemap textures from memory) | the one genuinely extraction-free path — and our journeys contain **no images** (the HTML is self-contained base64) |
| any **non-image** file "would need to be extracted before it can be used" (README FAQ 7); `M.extract()` writes decrypted data to disk | an MP4 or HTML must become a real file before `native.newVideo` / `webView:request` can open it |
| `read("*a")` in a single pass: ~200 MB unencrypted, ~100 MB encrypted per file | fine for 34 MB, out of scope for the 200 MB ceiling (`N-14`), useless for 1 GB (`RD-1`) |
| `aes-256-cbc` called as `cipher:encrypt(data, key)` with no IV/salt argument | deterministic for a given key unless the caller supplies an IV — verify in the spike before trusting it |
| benchmark: 1.6 GB / 18 383 files → +1.5 MB overhead, 0.2 s load (no debug) | the container itself is cheap; the cost is the decrypt-and-write |

### Fit for this feature

| goal (`DESIGN` §13) | does BinaryArchive help? |
| ------------------- | ------------------------ |
| hide the **bundled baseline** (free latest mp4/html) from casual browsing / reposting | **yes** — it is exactly the "assets without a plain file in the bundle" use case, and the free tier has no entitlement to leak |
| keep **paid** mp4 out of plaintext on disk while playing | **no** — video needs a file; `extract()` writes plaintext; a determined user copies it during the window |
| same for the paid HTML | **partly** — a local decrypting HTTP server would avoid a plaintext file, but adds a server dependency for one page |
| per-user protection (a leaked archive is useless to others) | **only if** the key becomes per-install and server-minted — that is our code, not the module's |
| survive a copied file | **no**; watermarking (`RD-4`) is the only mechanism that does |

So: the module is a good **container**, and a weak **protection**. It solves the free-tier problem
cheaply and the paid-tier problem only as one component of a scheme we would have to design anyway.

### Recommendation — split it in two

| id | scope | value | effort |
| -- | ----- | ----- | ------ |
| **RD-9a** | archive + AES the **bundled baseline** and any future in-app media, so the shipped mp4/html is not a plain file | real, immediate, no entitlement or server work: the free tier stops being copy-paste-able out of the `.app`/APK | 2 |
| **RD-9b** | paid content at rest: the **ciphertext stays durable in `journeys/<id>/`** (Application Support, `R-62`) so nothing is downloaded twice; only the decrypted playback copy goes to `system.CachesDirectory` and is deleted on close; key minted per install (bound to the activation, `§9.7`) rather than a constant | raises "copy the file" to "copy it while it plays", stops a shared archive working for anyone else, and keeps the re-download guarantee intact | 5–7 (key provisioning, deletion policy on crash, ciphertext hashes) |

For RD-9b, BinaryArchive is a *candidate*, not a dependency: we would use only its container and
key API for two file types, at a 100 MB per-file ceiling. A ~150-line chunked-AES reader of our own
would also support `RD-1` sizes and keep the FSM's per-file commit — decide in the spike.

Either way, neither is DRM. `DESIGN` §13 keeps saying so: the achievable goals are no enumeration,
attribution, and short-lived URLs.

### Spike S-O-3 (½ day, only if `RD-9a` or `RD-9b` is scheduled)

*Archive the fixture's `journey.mp4` + `journey.html` with AES, `load()` + `extract()` into
`system.CachesDirectory`, then `native.newVideo` and `webView:request` from there.*

**Pass**: both play, decrypt+write adds < 2 s for 34 MB, the plaintext file is gone after close **and
absent after a relaunch**, the ciphertext is still in Application Support (so no re-download), and
the same archive on a second install with a different key fails to decrypt.

**Fail/stop conditions**: extraction is unavoidable *and* deletion cannot be made reliable (a crash
mid-play leaves plaintext); the added latency on a mid-range Android device exceeds ~3 s; or the
IV/salt question cannot be answered, in which case encryption is a byte-scrambler and `RD-9a` alone
is worth doing.

---

## 5. How the three layers would compose

| layer | owns | may not |
| ----- | ---- | ------- |
| `index.json` + FSM | what is on disk, what is legal next | render, tick per frame |
| nanostores (`RD-6`) | the projection the UI subscribes to | persist, fetch, decide transitions |
| BehaviorTree (`RD-7`) | a multi-step *policy* over FSM events | be the source of entry state, run on `enterFrame` |

If only one is adopted, it should be **nanostores** — it removes code from a place that already
exists (the archive list), where BT would add a layer to a flow that does not exist yet.

---

## 6. Decisions this backlog does not make

| id | question | default until decided |
| -- | -------- | ---------------------- |
| OQ-13 | Is the UI state layer `journey.on` + `list()` (explicit) or nanostores (derived)? | **explicit** for v1; S-O-1 must beat it on line count and leak-freedom |
| OQ-14 | Is there a guided multi-journey flow in the product at all? | no flow, no tree; revisit if "download everything" is ever asked for |

Both are recorded in [`JOURNEY-STORE-REQUIREMENTS.md`](JOURNEY-STORE-REQUIREMENTS.md) §10 so the
choice is visible where the other decisions live.
