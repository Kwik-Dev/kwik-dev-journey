# Journey Store — resume sheet #2 (sets and language)

Branch **`feat/journey-store`**, 21 commits ahead of the first resume sheet (`a31fb4a`…`fef3045`),
pushed, **no PR**. `main` untouched. The first sheet, `JOURNEY-STORE-RESUME.md`, is still the entry point
for phases 0–6; this one covers what changed since and hands over #5 and #6.

Read this first, then the two issues (#5 sets, #6 language) — **their bodies are the specs**, including
the decisions already taken. Nothing in here overrides them.

---

## 1. What changed since the first sheet

Closed: **#2** (the movie was corner-addressed — `native.newVideo` anchors on its centre), **#3** (a page
shown again lost its native layers), **#4** (regions came from the content area, so the archive heading
sat under the notch). All three have evidence in `docs/evidence/journey-store/` and an entry in
`KNOWN-ISSUES` (§19 rewritten, §22, §23).

Added, all pushed:

* the layout is specced — `docs/JOURNEY-STORE-UI.md` + `docs/img/journey-store-ui-*.png` (normative for
  phases 4–6; where it and `DESIGN.md` §8 disagree, it wins)
* the content lifecycle is drawn — `docs/JOURNEY-STORE-LIFECYCLE.md` (4 mermaid diagrams, rendered PNGs)
* real content — `Scripts/journey_import_sessions.py` imports recorded sessions as journey folders;
  `out/v1` now holds the two cloud-sandbox sessions (34 MB each) plus the fixtures
* the latest page was rebuilt — slots 261×147 / 351×147 with captions and icon FULL chips, a title taken
  from `meta.json`, a one-sentence description, and a **`latest_landscape` page** with fixed geometry
  that rotation transitions to
* **language, first slice** (#6) — `language` on meta and catalog, derived `langs[]`, a language chip +
  dropdown in the archive strip, per-language `latest`/`newestComplete`, and one real **Japanese** fixture

## 2. Where #5 and #6 actually stand

| | state |
| --- | --- |
| #5 sets | **not started.** No `sets` in the schema, no bar, no settings sheet |
| #6 language | mechanism done for one language pair; **content** and **language-aware ids** outstanding |

Already decided (do not re-litigate — it is in the issue bodies):

* sets: abbreviations **authored**; the selected set's title under the bar with `NEW` when its latest is
  not downloaded; **the bar locks while a download runs**, with **cancel / pause / resume**; scroll the
  bar; a **settings** button for which sets show and their order
* language: `language` on the **journey**, not the set; `langs[]` derived server-side; the chip is per
  device (`index.ui.lang`); no cross-language fallback

## 3. Suggested order

The three deliverables in #5's "Suggested split" do not have to land together, and the first one is
useful today:

1. **Download controls** (pause / resume / cancel) + a "queue busy" state on the archive. The ledger
   already models `suspend → pending` and `cancel → pending` (`fsm.lua`, `T-3.4`), so this is UI plus one
   queue-clear call. It is the gate for the locked set bar, so it comes first.
2. **Language-aware ids** — the decision both issues wait on. `ID_RE` is `YYYY-MM-DD` or
   `YYYY-MM-DD-<digits>` and `index.json`, `journeys/<id>/`, `thumbs/<id>.jpg` are keyed by id, so today
   the Japanese fixture is `2026-01-01-2` and does not say which language it is. Namespacing
   (`ja/2026-01-01`) touches the publisher, `paths.lua`, the downloader and the index — decide before the
   catalog grows.
3. **Sets** — schema v2 (`sets[]` inside one catalog, preferred), then the bar, the badge, the settings
   sheet.
4. **Japanese content for the two real sessions** — a translation job (886 KB / 1.6 MB reports) and a
   **re-recording**, since the MP4s are screen recordings of the English article. Not code.

## 4. Where to touch what

| file | role now |
| --- | --- |
| `Scripts/journey_publish.py` | `--src/--check/--upload/--latest/--free/--language/--description`; `Meta`/`Entry`/`Catalog` dataclasses; `--check` validates ids, langs, latest-is-free |
| `Scripts/journey_import_sessions.py` | recorded session → `fixtures/sessions/<date>/`; `--import --publish --check`; descriptions from `fixtures/session-descriptions.json` |
| `Scripts/journey_dev_server.py` | local Worker stand-in: `/v1/catalog` ETag, `Range`, `--require-token` → 403 |
| `Solar2D/custom/journey/catalog.lua` | merge, `langs/lang/setLang`, `latestId` (per language), `newestComplete`, `rows()` (filters by language), staleness |
| `Solar2D/custom/journey/stores.lua` | `rows$`; **`getRows()` returns the cache, `refresh()` recomputes** |
| `Solar2D/custom/journey/layers.lua` | `slotRects()` (portrait stack / landscape columns), `slotLayout()` (writes `layerProps` unless the page is authored `_landscape`), `authoredRects()`, `currentRects()`, `bind()` |
| `Solar2D/custom/journey/ui.lua` | **safe** area: `content/margin/plate/strip/stripCentreY/surface` |
| `Solar2D/custom/components/journeyArchive.lua` | grid, states, paywall, footer, LATEST chip, **language chip + dropdown**, `journeyAuto*` scripted steps |
| `Solar2D/custom/components/journeyLatest.lua` | chrome on `latest` **and** `latest_landscape`: headline, description, captions, ARCHIVE chip |
| `Solar2D/custom/components/pageLayout.lua` | slot placement, FULL chips, **rotation → `gotoPage`** |
| `Solar2D/App/journey/latest_landscape.lua` + `components/latest_landscape/layers/` | the landscape page with fixed `layerProps` |
| `Solar2D/App/journey/index.lua` | the book's page list — `latest`, `latest_landscape`, `archive` |

## 5. Traps this branch already paid for

Everything below is measured; the entries are `KNOWN-ISSUES` §19, §22, §23 and `UI.md` §1 unless noted.

* **Native views are centre-addressed.** `native.newVideo(cx, cy, w, h)` puts the *centre* there. There is
  no `resize` method, but assigning `.width`/`.height` after create **does** resize. `translate(dx, dy)`
  is relative.
* **Native views are drawn above every Corona object and are not clipped to the content area.** A caption
  inside a slot rect is not overlapping, it is invisible — that is why the movie's label is above it and
  the report's below it in portrait, and why both chips sit under their slots in landscape.
* **Rotation cannot be fixed in place.** Re-assigning rects does nothing, and rebuilding the same page
  dies in `sceneHandler:20` (`appName` nil). It is a page transition to `latest_landscape` or nothing.
* **A page shown again does not re-run its layers' `create`** — `native_dir.lua` recreates the authored
  slot and then the native layer from `didShow`.
* **The store caches rows.** After changing language (or later, set) call `stores():refresh()`; a repaint
  alone shows the previous rows.
* **Regions come from the safe area** (`safeActualContent*`, `safeScreenOrigin*`). On a notched skin that
  is `375×734 at 0,44` vs `375×812`, and on the iPhone 6 skin `375×647 at 0,20` — the status bar is an
  inset too. Slot *positions* still convert to page coordinates through the **full** content height.
* **The Simulator delivers no synthetic tap to a Corona object.** Gate runs are driven by
  `env.journeyAutoNav`, `journeyAutoArchive`, `journeyAutoDownloadId`, `journeyAutoLang`, … in
  `Solar2D/main.lua`, commented out at rest. Any new interaction you need to verify wants a switch.
* **Mermaid**: no raw `<id>` in a label (an HTML tag), `wrappingWidth` decides node width, and the
  lifecycle PNGs are rendered at 15 px + 70 % resample. `docs/JOURNEY-STORE-*.html` is **gitignored** —
  the pictures are committed PNGs, the blocks in the markdown are the source.

## 6. Environment recipe

```bash
cd ~/workspace/kwik/kwik-dev-journey

# the dev lane (catalog + token-gated media on 8088)
export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret      # dev.lua carries a token minted with it
Scripts/journey_dev_server.py --require-token &

# republish the tree (after editing any journey folder)
python3 Scripts/journey_publish.py --check --out out/v1
python3 Scripts/journey_import_sessions.py --import --publish --check   # if the sessions changed

# the app
"$HOME/workspace/kwik/kwik-visual-code-CLI/kwik5-CLI/kwik" run .   # log: .kwik/logs/simulator.log

# tests — the floor
lua tests/run.lua                                   # 74
python3 Scripts/tests/test_journey_publish.py       # 29
```

Screenshots: `open -a "/Applications/Corona/Corona Simulator.app"` to raise the Simulator (a plain
`activate` did not work here when Chrome was frontmost), then
`osascript -e 'tell application "System Events" to tell process "Corona Simulator" to get {position, size} of window 1'`
and `screencapture -x -R"x,y,w,h"`. Skins are switched through `Window → View As`; iPhone X (`1125x2436`,
notched, `375×812`) and iPhone 6 (`750x1334`, no notch, `375×667`) are the two that matter.

## 7. Evidence conventions

OS-level `screencapture` only — `display.captureScreen` cannot see native views, so it is worthless for
anything with a movie or a web view. Log lines go beside the claim (`viewer video centre=188,300
size=359x202`, `orientation landscapeRight -> latest_landscape ok=true`), and every artefact in
`docs/evidence/journey-store/` is named after the gate or issue it proves.

## 8. State of the local app after this session

`out/v1` has 5 journeys: the two cloud-sandbox sessions (EN), the large fixture (EN), the fixture (EN) and
its **Japanese** twin `2026-01-01-2` (`langs: ["en","ja"]`). The Simulator's `index.json` is back to
`ui.lang = "en"`, the device skin is iPhone X, and every `journeyAuto*` switch in `main.lua` is commented
out. The dev server is **not** running.

## 9. Do not re-open

`§10.1` of `DESIGN.md` is still the download state machine (this branch only added a UI language and a
landscape page). The layout is decided in `UI.md`; the viewer's surface rules in `UI.md` §4.0. The
`2026-01-01-2` id is a documented stopgap, not an oversight — replacing it is item 2 of §3.

---

## 10. After the sets/language session (code half of #5 and #6)

`docs/JOURNEY-STORE-DESIGN.md` §4.2 is now schema v2 and is normative; `UI.md` §4.2 has the bar,
queue row and settings sheet. What landed, all on `feat/journey-store`:

| item | state |
| --- | --- |
| download controls (#5 item 1) | **done** — `downloader.pause/resume/cancelAll`, one downloader per process, queue row in the archive, bar + globe locked while busy, cancel empties the queue |
| language-aware ids (#5/#6 item 2) | **done** — local key is `<set>__<lang>__<id>`; the catalog keeps the date id; publisher writes `journeys/<set>/<lang>/<id>/` |
| sets (#5 item 3) | **done** — catalog v2 `sets[]`, per-set `latest`, `barSets` with NEW, settings sheet (`ui.sets.selected/shown/order`), rows filtered by set |
| language mechanism (#6) | **done** — per-journey `language`, derived `langs`, globe dropdown with endonyms, per-set *and* per-language latest |
| Japanese content (#6 item 4) | **not code, still outstanding** — the JA fixture ships; the two real sessions need a translated page and a re-recording |

Tests at this tip: `lua tests/run.lua` → **85 passed, 0 failed**; `python3
Scripts/tests/test_journey_publish.py` → **35 OK** (new: two sets, duplicate abbreviation, cross-set
id collision, language twin paths, bad language); `journey_publish.py --check` on the dev tree →
`ok: 5 journey(s) in 2 set(s) …` (sets `cloud/CS` with the two sessions, `fixtures/FX` with the large
fixture, the EN fixture and its JA twin).

`Scripts/journey_import_sessions.py` now publishes into `--set cloud --abbr CS --set-title "Cloud
sandbox"` by default, and its `repair_catalog` rewrites a v2 set's `latest`, not a flat catalog.

The header (`custom/journey/header.lua`) is shared by `latest` and `archive`: set bar, selected-set
title + `NEW`, globe and gear are one band on both pages. Switching set/language on `latest`
re-seats the native layers in place (`layers.rebind`) and repaints the chrome, rather than rebuilding
the page. The language chip is a header control, not a strip one.

**Partially verified in a Simulator** (iPhone X skin, 2026-12-03):

* `header-latest-set-fixtures.png` — the shared header on `latest` with two sets (`CS`, `FX`; the
  selected one filled), the globe, the gear, the selected title `Fixtures` + `NEW`, the page rebound
  to `Fixtures · 2026-01-01 (en)` by `layers.rebind` (log:
  `rebind page=latest source=downloaded id=fixtures__en__2026-01-01`), and captions reading real
  sizes (`VIDEO · 17 kB`, `WEB · journey.html · 1 kB`).
* `header-latest-settings.png` — the settings sheet over the latest page, with the two native
  surfaces hidden (`modal open=true — native surfaces visible=false`), which is the fix for a
  native view drawing above every Corona object.
* Set switching was driven by `env.journeyAutoSet` (the Simulator delivers no synthetic tap, §19);
  the tap handler is the same path. A v1 install's downloads were re-keyed on the first sync
  (`cloud__en__2026-11-28`, `fixtures__en__…`), so old media is not orphaned.

Still not captured: the archive's bar/queue row, pause/resume/cancel, landscape, the notched skin.

Traps found: `KNOWN-ISSUES` §24 (pause is suspend+restart; ids are keys; `shown` is a map).
