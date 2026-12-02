# Journey Store — implementation handoff

Read this first. It is the "state of the world" for whoever starts the implementation in a fresh
session; the specs are the reference, this is the entry point.

Everything below is either **decided** (with a doc reference) or **measured on this machine**. If a
claim here and a doc disagree, the doc wins — and then the doc is wrong and needs a commit.

---

## 1. Where things stand

| | |
| --- | --- |
| repo | `~/workspace/kwik/kwik-dev-journey` (Solar2D + Kwik 5, book `journey`) |
| branch | spec on `docs/journey-store-spec`; implementation on `feat/journey-store` stacked above it (phase 1–6 commits, `but status` for the stack) |
| target | `main` is untouched; the spec lands by PR when you are ready |
| tracker | [issue #1](https://github.com/Kwik-Dev/kwik-dev-journey/issues/1) — phase checklists, tick as you go |
| code | **phases 0–6 are implemented** on branch `feat/journey-store` (stacked on this spec branch): `Solar2D/custom/journey/{config,paths,index_json,catalog,format,fsm,bt,remote,stores,entitlement,downloader,layers,viewer,native_dir,ui}.lua` + `flow/download.lua`, `providers/{apple,polar}.lua`, `vendor/nanostores/`, components `journeyLatest` / `journeyArchive`, `Scripts/journey_publish.py` + `journey_dev_server.py`, and `tests/run.lua` (66 headless cases). Gates 0–6 passed on the Simulator; see issue #1 and `docs/evidence/journey-store/` |
| specs | `docs/JOURNEY-STORE-{REQUIREMENTS,DESIGN,PLAN,DIAGRAMS,ENVIRONMENTS,OPTIONS}.md` |

Decided already, do not re-open without cause: one non-consumable unlock including future journeys
(`AD-15`, `R-61`); Apple + Polar providers behind one gate (`AD-13`); per-layer base-dir switch
(`AD-12`); media fails closed (`R-50`); durable downloads in Application Support (`R-62`); entry
ledger table + behavior-tree procedure (`§10.8`, `§10.9`); nanostores for the archive grid
(`§7.3`); no Android in v1 (`C-6`); custom domain in front of the Worker (`AD-16`).

## 2. Read order (≈35 minutes, do not skip 3)

1. `JOURNEY-STORE-REQUIREMENTS.md` §5 (user stories) and §11 (DoD) — 10 minutes.
2. `JOURNEY-STORE-DESIGN.md` §3 (storage tiers), §4 (the three JSON schemas) — 10 minutes.
3. **`JOURNEY-STORE-DESIGN.md` §7.3, §10.8, §10.9** — the three places where the design makes a
   non-obvious choice (nanostores grid, ledger table, tree procedure). 10 minutes.
4. `JOURNEY-STORE-PLAN.md` phase 0 + the traceability matrix — 5 minutes.
5. `JOURNEY-STORE-ENVIRONMENTS.md` §3 (local dev) — skim.

Everything else is reference: consult it when a task needs it, not up front.

## 3. Phase 0 spikes (done — kept for the next project that needs the same measurements)

Four spikes, ~1 hour each, all on the Simulator. **S-0.1 and S-0.2 matter most** — they are the only
ones whose failure changes the viewer design. Record each result in `docs/KNOWN-ISSUES.md` with the
same evidence style already used there (symptom / evidence / verdict), then close the box on issue #1.

```bash
cd ~/workspace/kwik/kwik-dev-journey
"$HOME/workspace/kwik/kwik-visual-code-CLI/kwik5-CLI/kwik" run .   # simulator; log: .kwik/logs/simulator.log
```

| spike | do | pass | if it fails |
| ----- | -- | ---- | ----------- |
| **S-0.1** | from a throwaway component in `didShow`: `native.newWebView(...)`:request(`"journeys/2026-12-01/journey.html"`, `system.ApplicationSupportDirectory`) | the page renders with its red "APPLICATION SUPPORT FIXTURE" banner; its own JS runs | request from `system.DocumentsDirectory` after copying, or an absolute `file://` URL — `DESIGN` §8 only, nothing else moves |
| **S-0.2** | `native.newVideo(x,y,w,h)`:`load("journeys/2026-12-01/journey.mp4", system.ApplicationSupportDirectory)`:play() | `currentTime` advances across three samples | `media.newVideo` with an absolute path, or copy into Documents |
| **S-0.3** | bind the latest page through `layers` mode, then through `page` mode; log which `systemDir` each class used | one mode works, and the *other* pages still load their assets | if both fail: create the two views ourselves (geometry from `layerProps`, chips from `custom/fullscreen.lua`) |
| **S-0.4** | `iap.init` with the `DESIGN` §9.1 catalogue, `iap.purchase`, relaunch, `iap.restore` | fake purchase succeeds, `journey_store.txt` appears in Application Support, value survives relaunch | nothing to fall back to — this is the store; escalate before writing `entitlement.lua` |

The fixture is already staged — do not rebuild it:

```
~/Library/Application Support/Corona Simulator/Solar2D-52B884FC5FD39F0931A9FDCAC6357E5F/Application Support/
  index.json                        schema v1, entitlement.active = true
  journeys/2026-12-01/{meta.json, journey.html, journey.mp4, thumb.jpg}
```

`journey.html` is the real bundled page plus a red banner naming the path; `journey.mp4` is a 4 s
testsrc. Identical bytes to the bundle would make "downloaded vs bundled" unprovable.

**Evidence rule:** `display.captureScreen` (and `kwik screenshot`) do not capture native views —
an OS-level `screencapture` is the only proof (`C-9`). A spike "verified" from the log alone is not
verified.

## 4. Then the first three commits

Do not start with the UI. In this order:

1. **`T-2.1` + `T-2.2`** — `paths.lua` + `index_json.lua`. Pure Lua, no Simulator needed, unit-testable
   headless (`N-10`). Ship them with tests before any `display.*` code exists.
2. **`T-1.1`–`T-1.3`** — `Scripts/journey_publish.py` against the fixture. This gives the app a real
   server (`Scripts/journey_dev_server.py`) before it has UI.
3. **`T-2.6` + `T-2.8`** — façade, `boot()` wiring, env targets. After this, every later step is a
   module behind a working boot line and a `[journey]` log.

## 5. Traps already paid for — do not re-derive

| trap | evidence | consequence |
| ---- | -------- | ----------- |
| native `web`/`video` views ignore geometry assigned after create | `KNOWN-ISSUES` §3 | create at final size; rotation is destroy+recreate |
| taps never reach a native view, and a Corona object under it is invisible | §4, §5 | controls live only in the 34 px strip (`custom/fullscreen.lua` is the pattern) |
| `layer_web`/`layer_video` hardcode `system.ResourceDirectory` | `kwik/components/kwik/layer_web.lua:52`, `layer_video.lua:47,73` | hence `native_dir.lua` / `sourceMode` (`§6.2`, `§6.3`) |
| `env.props` is **not** the live table — `controller/index.lua:27-40` builds a fresh one for `App.new` | `C-12` | mutate `require("controller.Application").get().props` |
| `pageCommand.setDir` exists and is **never called** by the plugin | `bookstore/controller/pageCommand.lua:73` | do not wait for that hook |
| `layers = <expression>` breaks the CLI's scene reader | `KNOWN-ISSUES` §7 | keep the literal layer list; build dynamic UI in a component |
| `onInit` runs before `sceneGroup` exists | §8 | build in `didShow`, defer one frame |
| no page rebuild exists | §9 | a source change takes a page transition, not a reload |
| `display.captureScreen` misses native views | §10 | OS screenshot or it did not happen |
| nanostores calls a global `setTimeout` nothing defines — and `getValue` hits it, which `createDerived` calls first | `DESIGN` §7.3, `OPTIONS` §1 | shim + boot canary before the first store; the editor never hits it because it never unbinds |
| `iap_badger` has `removeFromInventory`, **not** `removeInventoryValue` (the bookstore wrapper is wrong) | `DESIGN` §9.1 | a copied call is `attempt to call a nil value` on refund |
| `iap_badger` v18 targets Play Billing 5 | `C-6` | Android cannot ship on it |
| `network.download` defaults to a **30 s idle** timeout and has no Range | `C-13`, `§10.2` | 30 s meta/html, 120 s mp4; resume via `network.request` + `Range`/`If-Range` (`R-58`) |
| `crypto.digest` cannot stream | `C-7`, `N-2` | size check mandatory, sha256 only ≤ 32 MB |
| `Solar2D/lua_modules/` is gitignored | `.gitignore` | vendor nanostores under `custom/journey/vendor/` (`T-2.7`) |
| Mermaid 12 sequence lexer ends text at `<br/>` | `DIAGRAMS` header | diagram rule, only relevant when editing docs |

## 6. Rules of engagement

- **GitButler owns writes** in this checkout (`but status` runs): `but commit -b <branch>`, `but push`,
  `but pull`. No `git commit`/`push`/`checkout`. Don't PR unless asked.
- **Never edit generated Kwik files** — `Solar2D/App/**/components/**/layers/*` and page files beyond
  a prelude line. All new Lua lives under `Solar2D/custom/`.
- **No secrets in the app.** `custom/config/env/*.lua` contains public identifiers only (`N-13`);
  publisher credentials come from the environment; Worker secrets via `wrangler secret put`.
- **Tests before UI** for the pure modules (`paths`, `index_json`, `catalog`, `format`, `fsm`, `bt`).
- **Tick issue #1 as phases close**, and append measured facts to `docs/KNOWN-ISSUES.md` — that file
  is the repo's memory, and every trap in §5 above is there because someone wrote it down.

## 7. What is still waiting on a human

| id | question | needed by | default if unanswered |
| -- | -------- | --------- | --------------------- |
| `OQ-1` | price tier + real product ids (Apple/Google/Polar) | phase 5 paywall, App Store Connect | placeholders in `config/env/*.lua`; the Simulator fakes purchases |
| `OQ-9` | is `journeys.kwiksher.com` ours to create? | phase 7 | `journey-api.<account>.workers.dev` |
| `OQ-2` | does `/v1/entitlement/apple` land before the beta? | phase 8 | `Scripts/dev_token.py` stands in (T-7.5) |

## 8. Session kickoff prompt

Paste this as the first message of the implementation session:

> Read `docs/JOURNEY-STORE-HANDOFF.md` in `~/workspace/kwik/kwik-dev-journey`, then
> `docs/JOURNEY-STORE-PLAN.md` phase 0. We are starting implementation on branch
> `docs/journey-store-spec`. Do S-0.1 and S-0.2 first: a throwaway component that opens
> `journeys/2026-12-01/journey.html` in `native.newWebView` and `journey.mp4` in
> `native.newVideo`, both from `system.ApplicationSupportDirectory`, then prove both at OS level
> (`screencapture`, not `display.captureScreen`). Record the results in `docs/KNOWN-ISSUES.md` and
> tick the boxes on issue #1. Do not start on `custom/journey/` until S-0.1 and S-0.2 report
> pass/fail.

## 9. Definition of done (v1)

Condensed from `REQUIREMENTS` §11; the full checklist is issue #1.

```
[ ] US-1 … US-10 pass, plus a device run for US-3/US-4
[ ] buyer path: sync → unlock → download → HTML → MP4 → close → rotate → reopen offline, fresh install, no restart
[ ] kill mid-download: index truthful, no playable partial file
[ ] index.json ↔ journeys/ agree both ways; complete means the files are there
[ ] publisher → app with no rebuild; unauthenticated media GET is 403
[ ] --check + Worker tests green; 8 OS screenshots + one full-download log excerpt
```
