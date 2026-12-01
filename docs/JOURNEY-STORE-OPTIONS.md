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
| `journey.list()` recomputing rows on every event (`§7.2`) | **replace** | `rows = createDerived({catalog, downloads, entitled}, …)` is exactly the pure derivation already specified — it just stops being called manually |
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

1. **`setTimeout` is missing.** `lib/create-store.lua:43` and `lib/create-map.lua:67` call a global
   `setTimeout(...)` for delayed teardown when the last listener unsubscribes — and
   `lib/lualib_bundle.lua` does **not** define it (grep finds no definition in the package, the
   plugin, or this project). In Solar2D that is `attempt to call a nil value (global 'setTimeout')`
   at the exact moment a component tears down its subscription, i.e. on the first page switch.
   Fix is small (a `timer.performWithDelay` shim), but it must be ours, and it must be tested.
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
| the download FSM (`§10.8`) | **no** | an 8-state table with 12 edges is smaller, inspectable and testable. A BT hides the same table behind tick order, and its `RUNNING` status wants a per-frame loop this app does not have |
| one journey's download with retry/backoff | **no** | already a table (`§10.5`, `§14`); a tree would duplicate it |
| **guided multi-journey flow**: "unlock → fetch everything → pause for cellular consent → stop on low space → resume later → open the newest" | **maybe, the real use case** | branching on user consent, space and network, with memory of where it stopped, is exactly what a tree expresses better than nested `if`s |
| first-run onboarding / paywall negotiation with fallbacks (restore → help → retry) | **maybe** | small today; if it grows past ~5 branches this becomes attractive |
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

---

## 3. How the three layers would compose

| layer | owns | may not |
| ----- | ---- | ------- |
| `index.json` + FSM | what is on disk, what is legal next | render, tick per frame |
| nanostores (`RD-6`) | the projection the UI subscribes to | persist, fetch, decide transitions |
| BehaviorTree (`RD-7`) | a multi-step *policy* over FSM events | be the source of entry state, run on `enterFrame` |

If only one is adopted, it should be **nanostores** — it removes code from a place that already
exists (the archive list), where BT would add a layer to a flow that does not exist yet.

---

## 4. Decisions this backlog does not make

| id | question | default until decided |
| -- | -------- | ---------------------- |
| OQ-13 | Is the UI state layer `journey.on` + `list()` (explicit) or nanostores (derived)? | **explicit** for v1; S-O-1 must beat it on line count and leak-freedom |
| OQ-14 | Is there a guided multi-journey flow in the product at all? | no flow, no tree; revisit if "download everything" is ever asked for |

Both are recorded in [`JOURNEY-STORE-REQUIREMENTS.md`](JOURNEY-STORE-REQUIREMENTS.md) §10 so the
choice is visible where the other decisions live.
