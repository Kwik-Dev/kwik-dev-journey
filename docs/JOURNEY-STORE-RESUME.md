# Journey Store — resume sheet (2026-12-02)

Where the implementation actually stands, what is left, and the commands that reproduce every claim.
The spec-era entry point stays `JOURNEY-STORE-HANDOFF.md`.

> **Superseded for the current state.** A later session closed issues #2, #3 and #4, added the layout
> reference, the lifecycle diagrams, real imported sessions, a `latest_landscape` page and the first slice
> of language support. Read [`JOURNEY-STORE-RESUME-2.md`](JOURNEY-STORE-RESUME-2.md) for that; this file
> remains the record of phases 0–6 as they were measured.

Branch: **`feat/journey-store`** (pushed, 11 commits stacked on `docs/journey-store-spec`; `main` is
untouched at `7f4b9e8`). No PR — none was asked for.

| gate | state | evidence in `docs/evidence/journey-store/` |
| --- | --- | --- |
| 0 — spikes S-0.1…S-0.4 | **pass** | `s-0-1a-*.png`, `s-0-1b-0-2-*.png`, `s-0-3-*.{png,log}` |
| 1 — publisher + dev server | **pass** | `--check` output, `gate-2-*` (the tree it wrote) |
| 2 — boot + index self-heal | **pass** | `gate-2-boot.log`, `gate-2-index.json{,.bad}` |
| 3 — download, kill, retry | **pass** | `gate-3-download.log`, `gate-3-kill.txt`, `gate-3-retry.txt`, `gate-3-downloading-device.png` |
| 4 — latest binding + fallback | **pass** | `gate-4-latest-source.png`, `gate-4-fallback-embedded.png`, `gate-4-sequence.txt` (one run) |
| 5 — archive, paywall, unlock | **pass** | `gate-5-locked-grid.png`, `gate-5-paywall.png`, `gate-5-downloading.png`, `gate-5-unlocked.png`, `gate-5-failed-retry.png` |
| 6 — viewer (HTML, MP4, rotation) | **HTML + toggle + rotation pass; MP4 cannot be placed** | `gate-6-device-{portrait,landscape}.png`, `gate-6-viewer-html.png` |

Tests at the tip: `lua tests/run.lua` → **74 passed, 0 failed**; `python3
Scripts/tests/test_journey_publish.py` → **29 OK**; `Scripts/journey_publish.py --check` → `ok: 2
journey(s), latest 2026-01-01, 8 role(s) verified`.

---

## 1. Run it

```bash
cd ~/workspace/kwik/kwik-dev-journey

# the tree the app downloads from (dev lane; media needs a token, catalog and thumbs do not)
export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret     # the dev lane's known non-secret
Scripts/journey_dev_server.py --require-token              # or --rate 1200000 to make a transfer slow
Scripts/dev_token.py --id 2026-01-01                       # mint one by hand; dev.lua already carries one
Scripts/journey_publish.py --check                         # 2 journeys, 8 roles
python3 Scripts/journey_publish.py --src fixtures/journeys/2026-01-01 --latest 2026-01-01 --force

# the app
"$HOME/workspace/kwik/kwik-visual-code-CLI/kwik5-CLI/kwik" run .    # log: .kwik/logs/simulator.log
```

Simulator setup that the evidence used: **`env.mode = "production"`** (no editor chrome — the layout
is wrong with it, KNOWN-ISSUES §20c) plus **`env.target = "dev"`** (keep the local backend), and a
device skin — `Window → View As → iPhone 6`. `Hardware → Rotate Left` fires a real orientation.

The Simulator delivers **no** synthetic clicks to Corona objects (§19), so page transitions and
viewer steps in a gate run are driven by three development-only switches in `Solar2D/main.lua`
(commented out at rest, each step logged as `[journey] … auto: …`):

```lua
env.journeyAutoNav      = "archive"     -- one-shot transition from the latest page
env.journeyAutoArchive  = "viewer"      -- paywall | purchase | viewer | delete | delete_all | download
env.journeyAutoViewerToggle = false     -- keep the viewer on the HTML surface
```

---

## 2. What is built

`Solar2D/custom/journey/`: `config`, `paths`, `index_json`, `catalog`, `format`, `fsm`, `bt`,
`remote`, `stores`, `entitlement`, `downloader`, `layers`, `viewer`, `native_dir`, `ui`; plus
`flow/download.lua`, `providers/{apple,polar}.lua`, `vendor/nanostores/` (patched, see
KNOWN-ISSUES §16). Components: `custom/components/journeyLatest.lua`, `journeyArchive.lua`.
Façade: `Solar2D/custom/journey.lua` + `boot{}` in `main.lua`. Server side:
`Scripts/journey_publish.py`, `Scripts/journey_dev_server.py`, `Scripts/dev_token.py`,
`Server/journey-api/README.md`.

One exporter file was touched, exactly as the rules allow: a prelude block in
`Solar2D/App/journey/latest.lua` (`require("custom.journey.layers").bind(...)`).

`journeySpike.lua` is still in `main.lua`'s component list (mode `"off"`). It is the phase-0 harness;
delete the file and the list entry once nothing else wants the probes.

---

## 3. What is left (three items, none of them code)

### T-2.5b — Polar, against the sandbox — needs a licence key

`providers/polar.lua` is written to the documented shape and its **state machine is tested**
(`tests/providers_spec.lua`: activate → GRANTED, relaunch + validate → GRANTED, network failure
inside `graceDays` → OFFLINE_GRACE, a record copied to another device → refused, revoked → REVOKED,
deactivate → file gone). What is *not* proven is the round-trip to `sandbox-api.polar.sh`, because
this machine has no licence key and no org id.

To close it: export the key and id (never into the repo), then

```lua
require("custom.journey.providers.polar").init{ sandbox = true, orgId = "<org>", salt = "<build salt>" }
… :activate("<key>", cb)   -- expect GRANTED, then relaunch and :validate(cb)
```

and record the four results in `docs/KNOWN-ISSUES.md` as §22.

### T-3.7 — Range resume — blocked by the platform

Measured three ways in KNOWN-ISSUES §18: `network.download` stages into `download-<uuid>` (nothing to
resume), `network.request` never calls back for a bounded `Range`, and a chunked `network.download`
has not flushed its file when its event fires. v1 restarts from zero, which still satisfies US-9
(`pending` → retry → `complete`). `remote._chunked` is kept behind `preferChunked` for a device run.
Re-test on a device before changing anything.

### Gate 6 — the MP4 surface cannot be placed on this Simulator

`native.newVideo` ignores create-time x/y, `resize()` and `translate()`; `media.newVideo` is not
available in this build (§19). The surface plays, the STORY↔VIDEO toggle works and rotation
recreates it — but it draws at the window's top-left. The one path that has ever landed a movie where
it was told is `layer_video` with the authored `layerProps/4` numbers; a viewer built on that (or a
device run) is the next attempt.

**Decision needed** (any one of them):
(a) supply the Polar key → T-2.5b closes;
(b) accept the platform limits → T-3.7 and the MP4 placement move to the phase-8 device run, and Gate
6 is closed as "HTML surface, toggle and rotation verified; MP4 placement measured and blocked";
(c) relax Gate 6 to the HTML surface for v1 (design §8 already contemplates it).

---

## 4. Traps already paid for

`docs/KNOWN-ISSUES.md` is the repository's memory; §12–§21 were all written from this work. Read §16
(nanostores port), §18 (no resume), §19 (video geometry, no synthetic clicks, `gotoPage` needs
`delay`+`duration`), §20 (editor-skin plate, absolute paths in `newImageRect`, QUEUED-forever,
`hypa`-mangled fixture), §21 (queue-before-record, thumbs only after download) before touching the
store's UI or downloader.

## 5. If you resume, in this order

1. `lua tests/run.lua && python3 Scripts/tests/test_journey_publish.py` — 74 + 29 green is the floor.
2. Pick (a), (b) or (c) above; (b) is the cheapest and is a docs edit plus a device-run item.
3. Only then touch code. The gates are measured; a change that is not re-measured is a regression
   waiting to be found by an auditor rather than by the tests.
