# Journey Store — reference UI layout (v1)

**Status:** normative for the Simulator UI of phases 4–6. This file is the text of record; the
pictures are committed under [`docs/img/journey-store-ui-*.png`](img) and are the ones quoted below.
Where `JOURNEY-STORE-DESIGN.md` §8 and this file disagree, this file wins (design §8.2 was written
before anything was measured); where this file and `KNOWN-ISSUES.md` disagree, the measurement wins.

Why it exists: the only layout defect the store has ever shipped (issue #2) was not a platform bug
and not an "archive page behaves differently" bug. It was three different ideas of where a rect's
origin is, used in the same screen. Issue #2's real cause is §1; the numbers are §3.

---

## 1. The one rule

**Every rect in this store is `(x, y, w, h)` with `(x, y)` = its TOP-LEFT corner. Every native view
and every Corona display object is ADDRESSED BY ITS CENTRE.**

So a rect may be handed to `native.newWebView` / `native.newVideo` / `ui.chip` / `display.newText`
only after being converted:

```lua
local cx, cy = x + w * 0.5, y + h * 0.5        -- rect → centre, once, at the call site
```

![centre versus corner](img/journey-store-ui-rule.png)

Three measured facts that make this non-negotiable (Simulator 3.0.0 build 2026.3736):

| call | measured behaviour |
| --- | --- |
| `native.newVideo(10, 10, 100, 60)` | drew from `(-40, -20)` — i.e. `x - w/2, y - h/2` |
| `native.newVideo(…):resize(w, h)` | `resize` is **nil** on the object; the pcall silently no-ops |
| `native.newVideo(…):translate(dx, dy)` | a RELATIVE move: `x` went `230 → 460` |
| `sceneGroup:insert(video)` | changes nothing about placement |

Corollaries, all of which have been violated once already:

1. Never write geometry after create. There is no `resize`; `translate` moves by a delta.
2. A movie made "at the window origin" was made **at the corner of the content area** — with a
   centre address that puts half of it outside the content area. In a device skin that half is the
   bezel.
3. The Kwik `video` layer looks correct because `layer_video` passes
   `targetObj:localToContent(0, 0)`, and an `anchorX/Y = 0.5` placeholder's local origin **is its
   centre**. A page slot is centre-addressed by accident of that pairing — do not copy it as if it
   passed a corner.

---

## 2. Regions

All of them derive from the content area the app actually owns on the current skin. No component may
hardcode a screen number.

```
content = (safeScreenOriginX, safeScreenOriginY, safeActualContentWidth, safeActualContentHeight)
margin  = max(8, floor(content.w * 0.02))
strip   = (content.x + margin, content.bottom - margin - STRIP,
           content.w - 2*margin, STRIP)                                 STRIP = 34
plate   = (content.x + margin, content.y + margin,
           content.w - 2*margin, content.h - 2*margin - STRIP)
surface = (content.x, content.y, content.w, content.h - margin - STRIP)  viewer only
```

* **content** — the **safe** area, not the whole surface: `safeScreenOrigin*` / `safeActualContent*`,
  falling back to the `actual*` values on a device with no cutout. Measured on the iPhone 12-class skin
  as `safe=375×734 at 0,44` against `actual=375×812 at 0,0`, and on the iPhone 6 skin as `375×647 at
  0,20` against `375×667` — the status bar is an inset too. `ui.content()` is the only reader, so every
  region below moves with it (issue #4).
* **strip** — a reserve in the bottom margin band of the content area, inset by the same `margin`
  on the left and right so the chips line up with the plate's edges. A native view covering it eats the taps
  (`KNOWN-ISSUES` §5), so nothing native may overlap it. Every control that must be tappable while a
  web view or a movie is on screen lives here, and only here.
* **plate** — the inset the composed screens use (header, cards, footer). `plate.bottom` is
  `strip.top`; the two regions do not overlap and nothing may be drawn in the gap between them
  because there is no gap.
* **surface** — the viewer's rect: full-bleed, no side margins, strip excluded. A movie is a piece of
  content, not a card; insetting it by 8 px manufactures a white frame that is indistinguishable from
  the letterbox and makes "the movie fills the plate" unmeasurable.

One helper per region, in `custom/journey/ui.lua`: `ui.plate()`, `ui.strip()`, `ui.surface()`,
`ui.viewport()`. A component that computes its own rects from `display.contentWidth` is out of spec.

### Chip row

The strip is one row. Chips are `88 × 22` (small pager chips `30 × 20`), vertically centred in the
strip, and placed by **edge**, never by a magic offset:

| chip | placement |
| --- | --- |
| leftmost (`STORY`, `ARCHIVE`) | left edge at `plate.x` |
| next (`VIDEO`) | previous right edge + 6 |
| rightmost (`CLOSE`, `LATEST`) | right edge at `plate.right` |

`y = strip.centreY` for every chip on every screen. This is what makes the STORY↔VIDEO toggle look
like a toggle: the chips do not move when the surface changes.

---

## 3. The numbers

`STRIP = 34`. Computed by the formulas in §2, in content points (the Simulator's `1pt = 1px` at
`scale = 0.5` on the iPhone 6 skin).

| | Kwik Portrait skin (320 × 480) | iPhone 6 portrait (375 × 667) | iPhone 6 landscape (667 × 375) |
| --- | --- | --- | --- |
| margin | 8 | 8 | 13 |
| content | 0,0 320×480 | 0,0 375×667 | 0,0 667×375 |
| strip (x, y, w, h) | 8,438 304×34 · centre 455 | 8,625 359×34 · centre 642 | 13,328 641×34 · centre 345 |
| plate (x, y, w, h) | 8,8 304×430 | 8,8 359×617 | 13,13 641×315 |
| plate bottom = strip top | 438 | 625 | 328 |
| surface | 0,0 320×438 | 0,0 375×625 | 0,0 667×328 |
| transport band (centre y) | 421 | 608 | 311 |
| movie (16:9 fit, above the band) | 320×180 @ centre 160,202 | 375×211 @ centre 187,296 | 523×294 @ centre 334,147 |
| grid list top | 70 | 70 | 75 |
| grid card | 272×54 @ x 24 | 327×54 @ x 24 | 609×54 @ x 29 |
| 4 rows end at | 318 | 318 | 323 |

Two things to read off this table:

* **The movie is letterboxed, never stretched.** `vw = surface.w`, `vh = vw * 9/16`; if `vh >
  surface.h - TRANSPORT` then `vh = surface.h - TRANSPORT`, `vw = vh * 16/9`. Centred in the surface
  above the transport band (§4.4). In portrait that leaves black above and below — that is correct
  and expected, not a layout bug. `VIDEO_ASPECT` is a named constant in `viewer.lua`, and a future
  clip with a different shape must be measured before that constant is changed.
* **The movie's bottom is nowhere near the chips.** In portrait the movie ends at y 401 and the chips
  sit at 642. The transport row fills the band at 591–625, and the rest of the gap is the letterbox.
  That is deliberate: controls belong at the bottom of the screen, at a position that does not move
  between STORY and VIDEO or between orientations.

---

## 4. The screens

### 4.0 The viewer owns the screen — applies to §4.3 and §4.4

Opening a journey is a mode change, not an overlay.

* **Opaque backdrop.** Before the native view is created, draw a rect covering the whole
  **surface** with a near-black fill (`0.02, 0.03, 0.04`) and insert it under the native view. A
  letterboxed movie leaves two thirds of the surface uncovered; without a backdrop the archive grid
  stays visible above and below it, which reads as a layout bug and is one (measured: the movie at
  `centre=188,300 359×202` with the grid rows still on screen).
* **One owner of the strip.** While the viewer is open the page's own strip row is hidden — the
  viewer's `STORY / VIDEO / CLOSE` are the strip. Two rows in one strip overlap (measured: the latest
  page's `DOWNLOADED · 2026-01-01` painted under the viewer's `CLOSE`).
* **Leaving the page closes the viewer.** A native view is outside the scene graph, so a page
  transition does not remove it: with the viewer open, `gotoPage("latest")` leaves the movie over the
  new page and both chip rows live. Every page component's `didHide`/`destroy` calls
  `viewer.close()`, and `viewer.close()` is idempotent.

Evidence for the last two, 2026-12-02, iPhone 6 skin: the scripted step
`env.journeyAutoArchive = "viewerback"` (a measurement-only branch of `journeyArchive.lua`)
opens journey `2026-01-01`, switches to video, then navigates to `latest`. The log has
`auto: goto latest with the viewer still open` and **no** `viewer close`, and the screenshot shows the
movie plus the latest page's chip row and the viewer's chip row on the same line.

### 4.1 latest — the authored Kwik page (not a store surface)

The page owns the layout; the store adds the chip row, one line of text, and the slot geometry.

* **Slot sizes are set before the scene builds them.** `layers.slotRects()` returns the two rects and
  `layers.slotLayout()` writes them onto the authored `layerProps`, because a native view cannot be
  resized after create (§1) — the authored `215×121` was about a third of the plate each and nothing
  on screen said which one was the movie.
* **Portrait: two rows.** Centred on the page's 480×320 design band — movie `261×147` (16:9, so it is
  letterbox-free), report `351×147`, 20 pt apart. In a 375×812 content that is `187,322` and
  `187,489`; the numbers are derived, never typed (§2).
* **Landscape: two columns, captions on one line.** Stacking in 375 pt of height gives each slot
  ~147 pt and leaves the report 780 pt wide — five to one, which is a strip, not a page. Side by side
  the movie keeps 16:9 on the left and the report takes the rest (authored `267×150` each at design
  `394,640` and `992,340`, i.e. `12..279` and `414..681` in an 812×375 content). Both captions sit on
  the same line above their slot, the title and the sentence stack above that line, and **both FULL
  chips sit under their own slot at its outer corner** — the movie's bottom-left, the report's
  bottom-right. On the caption line they landed in the middle of the page, over the sentence.
* **Landscape is its own page, not a re-layout.** Rotation cannot be fixed in place: once the stage
  transform changes, the native views and the Corona chrome disagree about where the content area is,
  and the logged rects stay exact while the surfaces draw away from their captions. Rebuilding the
  same page fails too (`composer.removeScene` + `app:showView` leaves the fresh create without
  `props.appName` → `sceneHandler.lua:20`). So `latest` and **`latest_landscape`** are two pages with
  their own authored `layerProps`, added to the book's `index.lua`, and `pageLayout` performs
  `gotoPage("latest_landscape")` / `gotoPage("latest")` on rotation — the one path that builds a page
  with its sceneProps. The transition is skipped while the viewer is open, because the viewer owns its
  surface and already re-creates it correctly.
* Authored geometry is not overwritten: `layers.slotLayout()` returns early for a page whose name ends
  in `_landscape`, and the chrome reads `layers.currentRects()` — derived rects for `latest`, the
  page's own `layerProps` for `latest_landscape` — so captions, chips and surfaces stay in one system.
* **The page has a headline**: the catalog entry's `title` (16 pt bold, centred) above the movie, and
  its `description` (11 pt, centred, wrapped, muted) below the report — the two blocks fill the space
  the slots left empty and are the same fields the archive row reads. Both come from `catalog.json`,
  so they update on sync without a rebuild; a journey with no description simply has no block.
* **Each slot is captioned**, in the store's chrome, outside the native rect where a Corona object can
  be seen: a glyph (play = movie, page = report) and `VIDEO · 34.0 MB · 1:27` / `WEB · journey.html ·
  886 KB`. The movie is labelled **above** itself and the report **below** itself: a native view is
  drawn above every Corona object, so a caption inside a slot rect is not overlapping, it is
  invisible — and the 20 pt between the slots is not enough for a 14 pt caption and a 26 pt chip.
  `layers.slotRects()` carries the line each one sits on (`labelY`), so the caption and the chip
  cannot drift apart. Without it the two native views are indistinguishable — they can show the *same* content,
  because a journey's MP4 is a recording of its own report.
* The FULL chip is an **icon button** (`▶ FULL` / `▤ FULL`), placed on its own caption line at the
  slot's right edge. Placing it 12 pt under a slot (the plugin's default) put it on the *next* slot's
  caption once the slots grew.
* `ARCHIVE` chip: left edge `plate.x`, `88 × 22`, `y = strip centre`.
* Source line (`DOWNLOADED · 2026-01-01` or `EMBEDDED`): right edge `plate.right`, `y = strip centre`,
  10 pt, 58 % grey.
* **The same header as the archive** (`header.lua`, §4.2): set abbreviations, selected set's title
  with `NEW`, the globe and the gear, drawn as the top band of the plate. `NEW JOURNEY READY` as a
  separate banner is gone — `NEW` lives next to the set title, on both pages.
* Switching a set or a language **re-seats the two native layers in place** (`layers.rebind()`:
  `web:request` / `video:load`, the same `properties` write `bind()` does) and repaints the chrome.
  It does not rebuild the page: a same-page rebuild dies in `sceneHandler` (§23). Embedded fallback
  restores the authored `properties` captured before the first `bind()`.
* Landscape derived slots start lower (`margin + 34 + 26`) so the header band does not sit on the
  headline; the authored `latest_landscape` page is already below it and is unchanged.

### 4.2 archive — grid

![archive, portrait](img/journey-store-ui-archive-portrait.png)

The archive is four bands, top to bottom, all derived from `ui.plate()` (issue #5):

* **Set bar**, `y = plate.y + 14`, `22` tall. One chip per visible set, `36` wide, `6` apart, labelled
  with the authored abbreviation (`CS`, `TW`, `FX`); the selected one is filled dark, the rest light
  grey. The bar scrolls horizontally (drag, clamped) when the sets do not fit. Its right end is the
  **globe chip** (`🌐 EN`, `46 × 22`, only when the catalog has more than one language) then the
  **gear chip** (`30 × 22`). The set chips, the globe and the gear are all **locked while a
  transfer runs**; the language menu hangs *below* the globe, over the grid, not over the strip.
* **Selected set's title**, `y = plate.y + 38`, 13 pt bold, left-aligned at `plate.x + 4`; `NEW`
  (10 pt, orange) is right-aligned on the same line exactly when that set's `latest` is not `complete`
  on disk. The pager (`‹ 1/2 ›`) shares this line when `rows > 4`.
* **Queue row**, `y = plate.y + 56`, only while something is moving or paused: `downloading · 42%`
  (or `paused · 42%`) at the left, then `⏸`/`▶` (`30 × 20` at `plate.right - 104`) and `✕`
  (`30 × 20` at `plate.right - 62`). These are the way out of the locked bar: cancel stops the
  transfer **and empties the queue**.
* Rows: `listTop = plate.y + 74`, `ROW_H = 62`, 4 per page, card `plate.w - 32 × 54` centred on
  `plate.centreX`. Thumbnail 44×44 at `plate.x + 46`; title at `plate.x + 76`, width `plate.w - 220`;
  state chip right-aligned at `plate.right - 52` (`OPEN`, `DOWNLOAD`, `QUEUED`, `42%`, `RETRY`,
  `UPDATE`).
* Footer line (`2 journeys · 17 kB on device`), 10 pt, `y = strip centre`, `x = plate.centreX`.
* `LATEST` chip, `92 × 22`, right edge `plate.right`, `y = strip centre`.
* An empty set keeps the bar and prints `Nothing published in this set yet.` at `listTop + 40`.

**The settings sheet** (gear, or a locked tap refused) lists every set as `✓ CS Cloud sandbox` with
`↑` / `↓` reorder chips and a `HIDE`/`SHOW` toggle, persisted as
`index.json → ui.sets = { selected, shown, order }`. Buttons, not drag: the Simulator delivers no
synthetic taps to Corona objects (§19), so a scripted gate (`env.journeyAutoArchive = "settings"`)
opens the sheet and the numbers are what is verified.

### 4.2b language

* `catalog.json` carries a derived `langs[]`, so the dropdown exists before anything is downloaded.
* The **globe chip is in the header's set bar** (right end, `🌐 EN` / `🌐 JA`), not in the strip: the
  language is a header control like the set selector. Tapping it opens the endonyms (`English`,
  `日本語`) *below* the bar. The chip and the dropdown are locked while a transfer runs (issue #5).
  The strip keeps only the footer line (centred) and the `LATEST` chip (right).
* Switching is per device (`index.json → ui.lang`), persisted on change, and **recomputes the row set** —
  the store caches rows, so a repaint alone would show the previous language's rows.
* Rows are filtered by `entry.language`; `latest` is per language, and the latest page's source line
  names the set, the date and the language it bound (`DOWNLOADED · Cloud sandbox · 2026-11-28 (en)`).

### 4.3 viewer — HTML surface

* `native.newWebView(surface.centreX, surface.centreY, surface.w, surface.h)`.
* No plate, no inset, no margin. The journey's own HTML is responsible for its own typography.
* Chips: `STORY` (active, blue) then `VIDEO` then `CLOSE`, per §2 — byte-identical rects to the video
  surface in §4.4, which is what makes the toggle look like a toggle.

### 4.4 viewer — video surface

![viewer, video, portrait](img/journey-store-ui-viewer-portrait.png)

![viewer, video, landscape](img/journey-store-ui-viewer-landscape.png)

* `native.newVideo(surface.centreX, (surface.h - TRANSPORT)/2, vw, vh)` with the letterbox rect
  from §3.
* Nothing is written to the object after create. No `resize`, no `translate`, no `isVisible`
  toggling to "move" it — a hidden surface is destroyed instead (`KNOWN-ISSUES` §3).
* Chip row identical to §4.3, same coordinates. Switching STORY↔VIDEO must not move any chip.
* **The transport band** (issue #7) is the bottom `TRANSPORT = 34` of the surface: the same y in
  portrait and landscape, directly above the strip, and never under the movie — a tap does not reach
  a native view, so a control drawn inside the movie's rect would be dead. Three parts, left to
  right: a `62 × 24` chip that reads `PLAY` / `PAUSE` / `REPLAY`, the seekbar (track, fill, knob, and
  one invisible hit rect `min(band, 28)` tall so the finger does not have to find a 4 pt line), and
  the readout `m:ss / m:ss` right-aligned on the band's right edge. Words, not media glyphs: a system
  font is not guaranteed to carry `▶` on every platform, and a missing glyph is a tofu box.
* The transport exists only while the movie is on screen. It is built with the video surface and
  destroyed with it — STORY destroys it, so nothing ticks `enterFrame` while the web view is up, and
  `close` destroys it with the rest. The seekbar is inert until `totalTime > 0` (the `"ready"`
  phase), seeks during a drag are throttled to one per 90 ms, and `enterFrame` does not touch the
  knob while the finger is down. A movie that comes back already finished (the object outlives
  STORY↔VIDEO) shows `REPLAY` at 100 %, not a `PLAY` that does nothing.

### 4.5 paywall and other modals

* A shade over the **plate** (not the content area, not the strip), opacity 0.55.
* Card `plate.w - 80`, height `120 + 30 * #actions`, centred on the plate.
* Actions: full-width chips `plate.w - 120 × 24`, stacked 30 apart from `card.top + 86`.
* The strip stays uncovered: whatever is under a modal is still reachable, and the modal never blocks
  the only way off the screen.

---

## 5. Invariants — the acceptance checks

A screenshot fails if any of these is false.

1. **Chips never move.** Same `y` on latest, archive, viewer-html, viewer-video, portrait and
   landscape; only `x` changes with the plate.
2. **No Corona object under a native view.** Anything tappable is in the strip or is a native view
   itself.
3. **No gap between plate bottom and strip top**, and no overlap. `plate.bottom == strip.top`.
4. **The surface never overlaps the strip**: `surface.bottom == strip.top`.
5. **The movie's aspect is the clip's aspect** (±1 pt). Measured from a screenshot, not asserted from
   code.
6. **Rotation recreates, never resizes.** After an orientation event there is a new native view
   created from the new surface rect; the old one is gone.
7. **Every log line names the rect it used.** `[journey] viewer video id=… centre=187,312
   size=375x211` is the pattern (portrait): if a rect is not in the log, it cannot be compared to a
   screenshot.
8. **The viewer is opaque.** No page content is visible anywhere in the surface rect while a journey
   is open — including above and below a letterboxed movie.
9. **One chip row, one owner.** Exactly one set of chips is visible; the page's strip row is hidden
   while the viewer is open, and restored when it closes.
10. **No surface outlives its page.** Navigating away with the viewer open destroys the native view
    and the backdrop; a later screenshot of any page shows no orphan movie or web view.
11. **No component reads `display.contentWidth` for layout.** `ui.viewport()` / `ui.plate()` /
   `ui.surface()` only.

## 6. Where the code stands against this reference

Measured on the iPhone 6 skin, 2026-12-02.

| # | item | state |
| --- | --- | --- |
| 1 | video surface addressed by centre | **done** (`viewer.lua`, `centre=188,300 size=359x202`) |
| 2 | `resize` / `translate` escape hatches removed | **done** |
| 3 | surface is full-bleed, not the plate | **done** — `ui.surface()`, log `centre=188,312 size=375x211` |
| 4 | chips and footers sit in the strip, not inside the plate | **done** — `ui.stripCentreY()` at every call site |
| 5 | `ui.strip()` / `ui.surface()` exist and are used | **done** |
| 6 | chip row placed by edge, not by magic offsets | **done** — `plate.x`, `plate.x + W + 6`, `plate.right` |
| 7 | opaque backdrop under the surface | **done** — `ui.content()`-sized rect, inserted before the chips |
| 8 | leaving the page destroys the surface | **done** — `viewer.close()` in both `didHide`s, idempotent |

Items 3–8 landed together (the backdrop and the close hook are what make the layout look right, so
splitting them would have produced a commit where the pictures in this document are still wrong).
Verified in the iPhone 6 skin: `viewer html centre=188,312 size=375x625`, `viewer video
centre=188,312 size=375x211`, STORY→VIDEO→STORY toggles without re-fetching the page, and
`gotoPage("latest")` with the viewer open logs `viewer close` and leaves no surface behind.

The page-lifecycle gap found the same day — returning to a cached Kwik page does not re-run its
layers' `create`, so `latest` came back blank after latest → archive → latest — is fixed in
`custom/journey/native_dir.lua` (recreate the authored slot, then the native layer, from `didShow`)
and recorded as `KNOWN-ISSUES` §22. It belongs to §4.1: a page slot must exist and be visible every
time the page is shown, not only the first time it is created.

## 7. Changelog

| date | change |
| --- | --- |
| 2026-12-02 | First version, written after issue #2's real cause was measured: `native.newVideo` is centre-addressed, §19 of `KNOWN-ISSUES` was wrong, and the viewer passed a rect corner. |
| 2026-12-03 | Issue #7: the movie gets a transport band (§3 movie row, §4.4). The movie is letterboxed above the band rather than centred on the whole surface, so its centre moved up 17 pt in portrait; both evidence pictures in §4.4 were re-shot. |

## 8. How the pictures are produced

The wireframes are hand-authored SVG in a scratch HTML page, screenshotted at 2× with
`--force-device-scale-factor=2` and committed as PNGs, because `docs/JOURNEY-STORE-*.html` is
gitignored (editor-rendered previews). They are drawn 1:1 in content points, so a ruler on the
picture is the same number as the table in §3. Nothing in the app reads them; if a region changes,
change §2 and §3 first and re-draw — never copy a number out of a picture.
