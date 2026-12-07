# Known issues — `journey` book

Things found while wiring `web` / `video` layers, layout guides and rotation in this
project. Each entry is something that was **measured on the desktop Simulator**
(Solar2D 3.0.0 build 2026.3736, Kwik plugin `20261127-1200`), not inferred from docs.

Status: `open` = unfixed by design or blocked by the platform; `worked around` = code
in `Solar2D/custom/fullscreen.lua` / `Solar2D/custom/guides.lua` / the page hook
compensates.

---

## 1. `portraitUpsideDown` rotates the stage — Simulator only — `open`

**Symptom.** Rotating the Simulator to upside-down turns the whole page over: chips read
vertically, the guides are sideways, everything looks corrupted.

**Evidence.**

```
[journey] orientation=landscapeLeft       content=874x402
[journey] orientation=portraitUpsideDown   content=874x402 -> laying out as portrait
```

`display.contentWidth/Height` do **not** change for this orientation — they stay at the
landscape size while the device is portrait — and Solar2D rotates the stage itself. The
page now takes the portrait arrangement for that event (same as landscape → portrait),
so nothing jumps or lands off-frame, but the picture is still drawn into a stage the
platform has already turned.

**Why it is a simulator issue.** `Solar2D/build.settings` lists

```lua
supported = { "portrait", "landscapeLeft", "landscapeRight" },
```

so a real build never receives `portraitUpsideDown`. The Simulator ignores that list —
Cmd+Left/Right rotates regardless — and it is the only source of the orientation.

**Not doing.** Rotating the scene group by 180° for that event would make it look upright,
but that is faking an orientation the app does not support, and it would diverge from what
the device build does.

---

## 2. The editor's guide frame is placed once — cosmetic — `open`

The green rectangle around the page is the plugin's own editor guide
(`editor.parts.guides`, drawn when `env.props.editor = true`). It is placed at create time
from design coordinates, so after a rotation it stays where the old stage wanted it and can
sit half outside the page. It is editor chrome only — absent in a production build — so it
is left alone. `custom/guides.lua` draws the guides actually used here (content frame, safe
area, red centre crosshair) and redraws on rotation.

---

## 3. Native `web` / `video` views ignore geometry after create — `open`

**Symptom.** Assigning `x`, `y`, `width`, `height` (or calling `:resize`) on the object a
replacement class built changes nothing visible; the view stays where it was.

**Evidence.** Two different runtime layouts were applied to the slots: the Corona chips
moved into the new positions, the native cards did not move at all. `obj.width` reads back
the value that was written, so the assignment is accepted and simply not honoured by the
view.

**Consequence.** A slot's rect is only ever read from `layerProps` **when the class builds
the view**. Re-placing it later requires the page to be built again — a page switch, not a
geometry write. Until that is done, the natives stay wherever they were authored, while
the plates and chips under them follow `layoutSlots()`.

**Variant observed in the Kwik Portrait Editor skin.** With the page laid out for portrait,
the `video` layer and the `FULL` chips land correctly while the `web` layer does not. The
two classes place themselves differently: `layer_web` resolves its frame through
`localToContent` of the plate plus `paddingX` / `paddingY` (its bytecode carries
`localToContent`, `paddingX`, `paddingY`, `imageWidth`, `imageHeight`), i.e. it captures the
plate's transform at create time; the movie is sized from plain properties. So a later move
of the plate — by `layoutSlots()`, or by the stage changing under it — is picked up
inconsistently: the movie's slot can end up right while the web view keeps the geometry it
computed once. Same root cause, one extra indirection. `open`.

---

## 4. Native views are outside the scene graph — `open`

The plugin re-centres the **sceneGroup** on rotation (`[center:orientation] … group x/y 0 0`).
`web` and `video` layers are native views attached outside that group, so they do not
inherit the transform. Everything Corona draws (`bg`, plates, guides, crosshair) is centred;
the natives are not. This is the root cause of "the movie is in the left bottom area in
landscape".

---

## 5. Taps never reach a native view's Corona listener — `worked around`

**Evidence.** A click sent to the web slot was delivered into the WKWebView's DOM
(`static text SESSION JOURNEY …` came back from the accessibility query) and **no** `tap`
event reached the scene. `layer_video`'s object refuses `addEventListener("tap")`
outright (`[fullscreen] video_placeholder does not take tap events`).

**Workaround.** `custom/fullscreen.lua` puts the tap on a Corona chip beside the slot
(`FULL`) and keeps a 34 px strip at the bottom free for a `CLOSE` chip — both on pixels no
native view covers. `isVisible` is used (not geometry) to hide the other slot while one is
full screen, because that is the one property the native wrappers do honour.

---

## 6. `<layer>_properties.lua` is not loaded at runtime — `worked around`

`kwik layer set <layer> key=value` writes `components/<page>/layers/<layer>_properties.lua`
and the CLI reports the change, but nothing in the shipped plugin reads that file: only
`kwik/editor/shape/index.lua` mentions `_properties` anywhere. Values written that way have
no effect.

**Workaround.** Edit the layer body (`<layer>.lua`) directly — that is also what the
exporter writes. Note the CLI regenerates the body on `kwik layer add … --force` and on
`kwik asset link`.

---

## 7. `layers = <expression>` breaks the CLI's scene reader — `worked around`

Making the layer list conditional

```lua
layers = FLAG and { … class = { "video" } … } or { … }
```

made `kwik asset check` report every model entry as `dangling` / `stale`: the reader parses
the `layers = { … }` literal, not Lua, so it saw no layers at all. Keep the literal, and
switch debugging on/off by editing the two `class = { … }` clauses.

---

## 8. `onInit` runs before the view exists — `worked around`

`UI.sceneGroup` is `nil` inside `onInit`; layers are created afterwards.
`onRobotlegsViewCreated` is **not** dispatched by plugin `20261127-1200`. Everything that
touches the scene group therefore has to be deferred one frame
(`timer.performWithDelay(50, …)`).

---

## 9. Rebuilding the current page is not available — `open`

Tried, in this order, to force a rebuild so the classes would re-place the natives:

| attempt | result |
|---|---|
| `pageAction:reload(true)` (the `page.reload` command) | returns `true`, **no rebuild** |
| `pageAction:gotoPage(current, …)` | returns `true`, **no rebuild** |
| `composer.gotoScene(composer.getSceneName("current"))` | **crashes**: bootstrap then requires `App.journey.components.latest.index`, which the CLI never generates |

The only rebuild Kwik offers is a transition to a **different** page. That is why a second
arrangement means a second page, not a second table of coordinates.

---

## 10. Video is deliberately off in development — by design

`Solar2D/main.lua` dev props set `turnOffNativeVideo = true`, and `layer_video` then creates
no movie at all (the plate stays). Production sets it `false`. The clip is H.264
1920×1080 25 fps (per `ffprobe`) and plays — `currentTime` advances 1.91 → 4.91 → 8.92 s
across three samples.

Neither `native.newVideo` nor `native.newWebView` appears in `kwik screenshot`
(`display.captureScreen` draws only the Corona framebuffer), so a CLI capture of a working
page looks blank. OS-level capture is the only way to see them.

---

## 11. `display.contentToScreen` does not exist in this build

The documented helper is absent (`attempt to call field 'contentToScreen' (a nil value)`),
so screen-position maths has to go through `display.screenOrigin*` /
`display.actualContent*` by hand.

---

## 12. S-0.1 — a native web view renders a page from Application Support — pass

**Do.** A throwaway component created `native.newWebView` and called
`:request("journeys/2026-12-01/journey.html", system.ApplicationSupportDirectory)`, plus a second
view on a probe page whose *body is produced by its own script*.

**Evidence.** `docs/evidence/journey-store/s-0-1a-webview-app-support.png` — the 1.69 MB baseline
page with its red `APPLICATION SUPPORT FIXTURE · journeys/2026-12-01/journey.html` banner.
`s-0-1b-0-2-js-video.png` — the probe page printing

```
JS RAN under file:
origin=file://
localStorage=OK(1)
sessionStorage=OK(1)
xhr=(function)
```

so `file://` here is **not** opaque for `localStorage`, `sessionStorage` or `XMLHttpRequest`.
The fixture page itself carries **no** `<script>` tag (`grep -c "<script" journey.html` → 0), which
is why the probe exists: "the page's JS survives" cannot be read off the real page.

**Placement.** `native.newWebView` places by its **centre**, not its top-left —
`lua_modules/kwiksher/kwik/components/kwik/layer_web.lua` says so and the measurement agrees: a
view created at `(40, 60, 160, 90)` landed half off the left edge, centred on that point. Pass the
centre when placing a page-sized view.

**Verdict.** Pass, no fallback. `webview:request(path, ApplicationSupportDirectory)` is the
mechanism the viewer uses; `system.DocumentsDirectory` and absolute `file://` URLs stay unneeded.

## 13. S-0.2 — a native video plays from Application Support — pass

**Do.** `native.newVideo(x, y, w, h)` + `:load("journeys/2026-12-01/journey.mp4",
system.ApplicationSupportDirectory)` + `:play()` on the staged 4 s testsrc clip.

**Evidence.** Three samples one second apart:

```
S-0.2 play ok=true totalTime=4
S-0.2 sample 1 currentTime=1.001620458
S-0.2 sample 2 currentTime=2.018690542
S-0.2 sample 3 currentTime=2.989080667
```

`docs/evidence/journey-store/s-0-1b-0-2-js-video.png` shows the colour-bar clip on the stage.
`video.isPlaying` reads back `nil` in this build — use `currentTime` advance, not `isPlaying`.

**Placement — not settled.** A view requested at `(250, 320, 460, 160)` drew its picture smaller
than the requested rect and not at its origin. Whether `newVideo` takes the origin (as the plugin
comment claims) or the centre is therefore **not** measured yet; T-6.1 measures it before the
viewer is laid out. What is proven here is playback from Application Support.

**Verdict.** Pass for playback, no fallback. Geometry is carried to T-6.1 as a known unknown.

## 14. S-0.3 — the per-layer base-dir override works; `layers` mode wins — pass

**Do.** `custom/journey/native_dir.lua` wraps `components.kwik.layer_web` / `.layer_video`
`create`, and swaps `UI.props.systemDir` + `wwwDir` / `assetDir` only for the create call
(design §6.2). The latest page prelude then set `baseDir = system.ApplicationSupportDirectory`,
`dirPrefix = "journeys/2026-12-01/"`, `isLocal = true` on the two instance modules.

**Evidence.** With the override in place the plugin itself reports the new prefix:

```
[journey] native_dir installed
[spike] S-0.3 bound web/video -> journeys/2026-12-01/
	layer_web.lua:3>	@@@@	journey.html	journeys/2026-12-01/
[spike] S-0.3 web.obj=true video.obj=true video.currentTime=1.25744875 video.totalTime=4
[spike] S-0.3 props.systemDir=userdata: 0x104ca077a wwwDir=App/journey/assets/www/ assetDir=App/journey/assets/
```

`docs/evidence/journey-store/s-0-3-layers-mode.png` — the latest page showing the fixture's banner
in the web slot and the testsrc clip in the video slot, both read from Application Support.
`props.systemDir` / `wwwDir` / `assetDir` are back to their app values after the two creates, which
is the whole point of a per-layer override: nothing else can see it.

**The other page.** Starting at `archive` with the override installed builds normally:
`s-0.3 page=archive builds with native_dir installed; props.systemDir=userdata imgDir=App/journey/assets/images/`
(`docs/evidence/journey-store/s-0-3-archive-page.png`). The journey book has no page with an image
layer yet, so "a page with images is unchanged" rests on the restored props plus this build, not on
a rendered poster.

**`env.page` is not the page.** The first version of the prelude binding read
`require("env").page`; booting with `env.page = "archive"` then made `latest.lua` require
`App.journey.components.archive.layers.web_placeholder_web`, which does not exist, so
`App.journey.latest` failed to load and the context fell back to the legacy
`components.latest.index` path — the same dead end as §9. The page's own name is the scene name's
last segment (`local page = tostring(sceneName):match("([^.]+)$")`). `layers.bind(book, page)` in
T-4.2 must use that, not `env.page`.

**Verdict.** Pass — `config.sourceMode = "layers"` (design AD-2/AD-12 becomes a measurement). Page
mode is not needed and stays unbuilt; it would blank any bundled image on the page it runs on.

## 15. S-0.4 — `iap_badger` on the Simulator: purchase, relaunch, restore — pass, with three corrections

**Do.** `iap.init` with the design §9.1 catalogue, `simulatorPrice = "$9.99"`, a throwaway salt,
`debugMode = true`; then `iap.purchase`, a relaunch, and a restore from an empty inventory
(`doNotLoadInventory = true`).

**Evidence.**

```
[spike] S-0.4 loadProducts journey_archive title=Journey Archive localizedPrice=$9.99 type=inapp
[spike] onPurchase fires
[spike] S-0.4 purchase callback product=journey_archive value=true
[spike] S-0.4 saveInventory() called
[spike] after purchase Documents/journey_store.txt PRESENT 73 bytes: 26504482b5f05244605bd28eca59f8ac{"unlock_journey_archive":{"
-- relaunch --
[spike] S-0.4 after init value=true
[spike] S-0.4 relaunch value=true (must be true)
-- restore, starting from an empty inventory --
[spike] S-0.4 restore from empty inventory: before=0
[spike] onPurchase fires
[spike] S-0.4 restore callback product=journey_archive first=true value=true
[spike] S-0.4 after restore value=true
[spike] after restore Documents/journey_store.txt PRESENT 73 bytes: 2650448…
```

**Correction 1 — the library never saves by itself.** `saveInventory()` is public
(`iap_badger.lua:632`) and has **no internal caller**; nothing on the purchase, restore or refund
path writes the file. `getInventoryValue` returns `true` from memory while
`journey_store.txt` does not exist, so a relaunch loses the purchase. The store must call
`iap.saveInventory()` after every grant and every revoke.

**Correction 2 — it saves to `Documents`, not Application Support.** `DefaultLocation =
system.DocumentsDirectory` (`:291`) and `ValidLocations` is
`{ Documents, Caches, Temporary }` (`:293`) — Application Support is not a legal target and
`changeDefaultSaveLocation` is not exported. `journey_store.txt` therefore lands in
`system.DocumentsDirectory`; `index.json` stays in Application Support. Design §9.1/§9.2 said
"next to index.json" and is now corrected. Consequence: the inventory file is in the directory
iOS backs up — harmless for a 73-byte hash+flag that the index cache also carries, and
`R-62` (durable *downloads* in Application Support) is unaffected.

**Correction 3 — a Simulator restore is a dialog, not a function.** `iap.restore` in debug mode
calls `fakeRestore()`, which shows an alert whose options are *Simulate time out / Simulate fail /
Cancel / **Restore products***; only the fourth re-grants. `docs/evidence/journey-store/` keeps the
log excerpt, and the harness pressed the button through System Events:
`click button "Restore products" of sheet 1 of window 1 of process "Corona Simulator"`.
A purchase is the same story — `fakePurchase` asks *Successful / Cancelled / Failed*, and Return
takes the first button.

**Verdict.** Pass. Phase 5's gate can rely on the store; `entitlement.lua` must call
`iap.saveInventory()`, and the paywall must not report a purchase as durable before that call
returns without error.

## 16. The vendored nanostores port needed four patches before it ran at all — `worked around`

**Symptom.** `require("nanostores")` loaded, but every use died, one bug at a time:

```
create-store.lua:28  bad argument #1 to 'pairs' (table expected, got function)
create-store.lua:29  attempt to call upvalue 'init' (a table value)
create-derived.lua:15  attempt to call method 'map' (a nil value)
stores.lua:108       attempt to perform arithmetic on a table value
```

**Evidence.** Each line is one run of the app; the fixes are in
`custom/journey/vendor/nanostores/` and marked `PATCHED`:

| file | what the generated Lua did | patch |
| --- | --- | --- |
| `lib/create-store.lua` | on the first `listen`, printed the initial value with `pairs(init)` **and then** called `init(_G)` | only call it when it is a function |
| `lib/get-value.lua` | read the value from the listener's **first** argument, which is `_G` because listeners are called as `(self, value)` | take the second argument |
| `lib/create-derived.lua` | called `stores:map(…)`, a TypeScriptToLua method nothing installs on Lua tables | plain loops |
| `lib/create-derived.lua` | `__TS__ArrayIsArray(aStore)` is true (a store is a plain table), so the loop ran over zero elements; and `cb(_G, __TS__Spread(values))` handed `cb` one table instead of N values | a store is recognised by its `listen` method; `unpack` the values |

**And one thing that is not a bug but still shapes the layout.** The Kwik plugin wraps `require` and
rewrites `lib.effect` → `nanostores.lib.effect` (the wrapper is visible commented-out in
`lua_modules/index.lua` and live in `kwik.lua`). Requiring the vendored copy by an absolute name
therefore resolves *inside the rewrite*: `require("custom.journey.vendor.nanostores.lib.effect")`
came back as `custom.journey.vendor.nanostores.nanostores.lib.effect`. So the vendored files keep
their original `require("lib.…")` names, `journey.boot` prepends
`custom/journey/vendor/?.lua` to `package.path`, and the plugin's rewrite then lands on the vendored
`nanostores/lib/*.lua`. The headless suite (`tests/run.lua`) installs the same one-line mapping.

**Verdict.** Worked around, and `stores.canary()` is the regression test: it creates a store, derives
a value and writes once, so any of the four patches going missing fails at boot with
`[journey] stores canary=FAILED` instead of a blank archive. `tests/stores_spec.lua` runs the same
canary headless.

## 17. `iap_badger`'s salt must be stable across app updates

**Do.** Compare §15's first boot with a second one after the salt changed.

**Evidence.** Boot with the S-0.4 spike's salt wrote `journey_store.txt`; the next boot, using a
different salt, logged `[journey] store inventory=bad_hash — prompting restore` and emptied the
inventory. A hash is computed over `salt .. contents` (`iap_badger.lua:313`), so *any* salt change
reads as tampering and the inventory is cleared.

**Consequence.** A per-build salt — which is what the siteground Polar demo does for its own
activation file — would erase a paid purchase on every App Store update, and the user would see the
archive lock itself until they pressed Restore. The store therefore uses one stable salt
(`journey-inventory-v1`), and a change to it is a migration, not a build step.

**Verdict.** Worked around by policy, recorded here so nobody "improves" it back into a per-build
value.

## 18. `network.download` stages into its own temp file, so a killed transfer cannot be resumed — `open`

**Symptom.** A journey killed mid-`mp4` left `index.json` at `downloading` and **no** `.part` file
anywhere in Application Support, so there was nothing for a `Range` request to continue from.

**Evidence.** After a kill at ~15 MB of a 65 MB clip the sandbox held:

```
download-E33DA988-5B58-4DC9-8A73-4D77381A2BF7   19595264 bytes
[journey] fsm id=2026-02-01 … downloading
files = { html, meta }        ← the mp4 was never committed
```

`network.download` streams into `download-<uuid>` in `baseDir` and only renames it to the requested
filename on the `ended` event. The uuid is generated per call, so the next run cannot find the
bytes, and the name it *does* ask for never exists mid-flight.

**The append path that should have solved it fails on this build too.**
`remote._chunked` fetches `Range: bytes=N-M` windows and appends them. On the Simulator:

* `network.request` with a bounded `Range` **never calls its listener back** (no `ended`, no error,
  no timeout event) — the only log line was the request being started;
* `network.download` into a chunk file *does* call back, but the chunk file is not on disk yet when
  the event fires, so every window read back empty.

**Consequence, and what ships.** v1 downloads with one `network.download` and, when a `.part` exists
from an older run, deletes it and restarts from zero (`remote.download` logs
`resume unsupported on this build — restarting … from zero`). The ledger is unaffected: `US-9`'s
guarantee is that a kill leaves `pending` and a retry succeeds, which it does — it just costs a
re-download. `R-58`'s Range resume stays in `remote._chunked` behind `preferChunked` for a device
run, where the platform API is the real `NSURLSession` and not this Simulator shim.

**Boot hygiene.** Each killed attempt leaves one `download-<uuid>` behind, so `journey.boot` sweeps
`download-*`, `dl-*.part` and `*.chunk` from Application Support and logs
`[journey] boot swept 1 interrupted transfer file(s)`.

**Two more measured during the same gate.**

1. **`complete` must check every declared role.** The first reconcile promoted a half-downloaded
   journey to `complete` because it only compared the html's size against `meta.json` (R-14 says
   every mandatory role). It now walks every role in `meta.files` and demotes a record whose mp4
   vanished, with `lastError = "recovered without mp4"`.
2. **A node resolved inside its own tick needs a re-tick.** `bt.action` claims the pending slot
   before running, because a cached thumbnail answers synchronously: the result was stored and
   nobody ever sent the next event (`bb.__again`). The thumbnail is now fire-and-forget — it is
   artwork, not part of the journey (R-60) — so the tree never waits on it at all.

## 19. `native.newVideo` is CENTRE-addressed; the viewer was passing a rect corner — `closed`

**Symptom (as first recorded).** The viewer created a video at `(260, 120, 320, 180)`; the clip drew
at the window's top-left instead. `media.newVideo` was unavailable, `resize` did nothing, and the
conclusion written here was "position, size-after-create and translation are all ignored".

**That conclusion was wrong, and this section is the correction (2026-12-02, Simulator 3.0.0 build
2026.3736, iPhone 6 skin).** Four measurements, one run each:

| call | measured |
| --- | --- |
| `native.newVideo(10, 10, 100, 60)` | drew from `(-40, -20)` — the view's CENTRE went to `(10, 10)` |
| same, then `v:translate(0, 600)` | moved to y 833; still visible in the window's bottom bezel |
| same, then `v.x = 60 v.y = 60` | honoured — drew from `(-90, -24.5)` |
| `v:resize(w, h)` | **`resize` is nil** on the object; the pcall silently no-ops |
| `v.isVisible = false` | honoured (this is what hides the latest page's own movie) |

So: create-time position IS honoured, post-create `x`/`y` and `translate` ARE honoured,
`isVisible` IS honoured, `resize` does not exist, and **native views are not clipped to the content
area** — they draw across the whole Simulator window, over the skin.

**What actually happened.** `native.newVideo` anchors on its centre. The viewer passed the plate's
top-left corner, so the movie's centre landed on that corner and half of it fell outside the content
area — over the bezel in a device skin. The latest page never had the bug because its `video` layer
passes `targetObj:localToContent(0, 0)`, and an `anchorX/Y = 0.5` placeholder's local origin *is* its
centre: two centre conventions cancelling. Issue #2 was a coordinate convention, not a platform fault.

**Two more things the same run proved.**

* A native view does not follow the scene graph, so it survives a page transition. With the viewer
  open, `gotoPage("latest")` left the movie over the new page and two chip rows in one strip. Every
  page component now calls `viewer.close()` from `didHide`; `close()` is idempotent.
* Because geometry writes are honoured, a surface can be PARKED instead of destroyed: `viewer.lua`
  moves the inactive surface to `-8 * contentWidth, -8 * contentHeight`, keeps the web view's DOM and
  the movie's playback position, and un-parks it on toggle. The park point must clear the **window**,
  not the content rect (parking at content y 833 left the clip visible in the bezel). Destroy is kept
  for rotation — the rect must change and there is no resize.

**Evidence after the fix** (iPhone 6 skin, 2026-12-02): `gate-6-video-in-plate.png` — the movie
letterboxed on the backdrop with the chips in the strip; `gate-6-toggle-back-html.png` — STORY after
a VIDEO round trip, page not re-fetched, chips unmoved; `gate-6-after-leave.png` — `gotoPage("latest")`
with the viewer open, nothing left behind. Logs: `viewer html centre=188,312 size=375x625`,
`viewer video centre=188,312 size=375x211`, `viewer close id=2026-01-01`.

**The layout itself is specced in `docs/JOURNEY-STORE-UI.md`** (§1 the centre rule, §4.0 the viewer
owns the screen), with the pictures in `docs/img/journey-store-ui-*.png`.

## 20. Four things the device-skin run and the thumbnail path exposed — `worked around`

**20a. A thumbnail was downloaded and never committed.** `remote.fetchThumb` handed
`network.download` the name `thumbs/<id>.jpg.part` and its `ended` listener called `onDone` without
renaming it, so the index recorded `"thumbs":{"2026-01-01":{"bytes":0,…}}` while the real bytes sat
in a `.part` file. Fixed: mkdir, download to `.part`, check the size, `paths.rename` to
`thumbs/<id>.jpg`, report the committed size. The boot sweep now also clears `thumbs/*.part` and
`thumbs/download-*` (the library's own staging names).

**20b. `display.newImageRect` refuses an absolute path.** `newImageRect(group, absolutePath, w, h)`
returned `nil` and the next line died with "attempt to index local 'thumb'". The 3-argument form
wants a *filename* plus a base directory: `newImageRect(group, "thumbs/x.jpg",
system.ApplicationSupportDirectory, w, h)`.

**20c. The editor skin's plate is not the device's content area.** Every component laid itself out
inside a hardcoded 480×370 rect measured from the Kwik Portrait Editor skin. In an iPhone 6 skin
(750×1334, content 375×667) the chips landed mid-screen and the footer was clipped. `ui.plate()` now
derives the area from `display.actualContentWidth/Height` + `screenOrigin*`, and boot logs the three
numbers:

```
[journey] boot content=375x667 actual=375x667 origin=-0,-0 plate=359x617 at 8,8
```

**20d. A finished download stayed "QUEUED" forever.** `_finish` published the queue map *before*
clearing `self.current`, so the id was always in it and `catalog.rows` preferred "queued" over the
record's own state — a failed download showed QUEUED instead of RETRY in the grid. Clear then
publish.

Also measured while fixing 20c: with `env.mode = "production"` the editor chrome is gone
(`editor = false`, guides off) and `env.target = "dev"` keeps the local backend, which is the
combination every device-skin screenshot in `docs/evidence/journey-store/` now uses.

## 21. Two ordering bugs that made correct features unreachable — `open`

**21a. A live download could only ever say QUEUED.** `catalog.rows` checked the queue map before
the record's own `downloading` status, and `downloader.queueMap()` included `self.current`. The
running journey was therefore always "queued", so the `downloading` badge and the progress bar were
dead code — the Gate 5 screenshot showed QUEUED where the plan wanted a percentage. Fixed on both
sides: only *waiting* journeys are in the queue map, and `downloading`/`verifying` win over `queued`.
`gate-5-downloading.png` now shows `100%` and a bar.

**21b. Thumbnails were only fetched after a download.** `fetchThumb` was called from the download
path alone, so a *locked* card had no artwork even though `thumbs/<id>.jpg` was published and the
catalog listed it (T-2.4: "thumbs appear for locked entries too", R-54: they are shop-window
content, not paid media). `journey.prefetchThumbs()` now runs at the end of every catalog sync, for
every entry, before any download exists.

## 22. A hidden-then-shown page does not re-run its layers' `create`, so the latest page came back blank — `fixed`

**Symptom.** `latest → archive → latest` returns an empty plate: no movie, no story. Nothing errors.
Found while closing #2 (issue #3); not caused by it — the object was already lost on the first page
transition, and closing the viewer only removed what had been covering the hole.

**Measurement.** Temporary logging in the `native_dir` wrappers, one round trip:

```
create video_placeholder base=<App Support>     create web_placeholder base=<App Support>
show video obj=true x=187.5 y=253.5 …           show web obj=true …
show video obj=false                            show web obj=true … visible=false
```

`create` never fires again — Composer reuses the scene and only the `show`/`hide` phases run — so the
two facts that break the page are:

* `layer_video.didHide` does `obj:removeSelf()` and `self.obj = nil` (non-singleton branch), while
  `layer_web.didHide` only sets `isVisible = false` and survives. That asymmetry is why the movie
  vanished and the story did not.
* `layer_video.create` has already removed the authored placeholder (`sceneGroup[target]`) when it
  built the movie the first time, so a naive "call create again" fails with
  `attempt to index local 'targetObj' (a nil value)` — measured.

**Fix.** `custom/journey/native_dir.lua` wraps each bound layer's `didShow`: when its `obj` is nil it
first re-creates the authored placeholder (the layout layer, `App.<book>.components.<page>.layers.
<target>`), then the native layer itself, and logs
`[journey] layers recreated video_placeholder on show ok=true`. Doing it in `didShow` puts it before
any component that arms a tap or measures the slot (`pageLayout` does), so the FULL chip ends up
wired to the object that actually exists.

**Evidence** (iPhone 6 skin, 2026-12-02): `lifecycle-after-return-portrait.png` and
`lifecycle-after-return-landscape.png` — the movie and the `DOWNLOADED · 2026-01-01` line are back
after the round trip, portrait and after `Hardware → Rotate Left`.

## 23. Rotation corrupts the latest page, and it cannot be repaired in place — `fixed`

**Symptom.** Rotate the Simulator on `latest` and the native slots draw away from the Corona chrome
around them: the title and captions sit where the layout says, the movie and report sit somewhere
else. Portrait is correct before the first rotation.

**Measured.** With the slots at `173,187 323x182` and `575,187 449x182` in an 812×375 content and an
identity scene group (`x=0 y=0 s=1/1`), the surfaces still drew off their rects. Re-assigning
`x`/`y`/`width`/`height` afterwards did not move them. Two things that look like fixes are not:

* `composer.removeScene` + `app:showView(samePage)` → `sceneHandler.lua:20: attempt to concatenate
  field 'appName' (a nil value)`; a rebuilt page does not get the `sceneProps` a real transition
  carries. `composer.gotoScene("custom.commands.page_reload")` fails the same way.
* `layers.slotRects()` was already correct for landscape, so the rects were never the problem.

**Fix.** A second page. `App/journey/latest_landscape.lua` + `components/latest_landscape/layers/`
carry fixed landscape `layerProps` (two columns: movie 267×150 at design `394,640`, report 267×150 at
`992,340`, which maps to `264,187` and `547,187` in an 812×375 content), the page is added to
`App/journey/index.lua`, and `pageLayout` performs `gotoPage` in both directions on orientation —
150 ms debounce, skipped while the viewer is open. `layers.slotLayout()` refuses to overwrite an
authored page, and the chrome asks `layers.currentRects()` instead of assuming the derived rects.

Verified: `[pageLayout] orientation landscapeRight -> latest_landscape ok=true`,
`orientation portrait -> latest ok=true`, both screenshots captured; the layout is right in both
directions with no console errors.

## 24. Pause cannot pause the network, and a transfer is addressed by a key, not a date — `note`

Two facts found while wiring issue #5's download controls and the set/language namespace. Neither is
a bug; both cost an hour if they are rediscovered.

* **`pause` is `suspend` + cancel + restart.** Solar2D's `network.download` has no pause, and this
  build's resume path restarts from zero anyway (§18), so `downloader.pause()` applies
  `downloading --suspend--> pending`, cancels the handle, holds the pump and keeps the queue. Resume
  re-enqueues the same id. The ledger is truthful (`pending`), the bytes are not preserved. A network
  callback can still fire after `_finish()` cleared the tree, so `_tick` returns early when
  `self.tree` is nil.
* **Ids are namespaced.** The catalog's `id` is still the date (`2026-11-28`), but every local
  address — `index.json → downloads`, `journeys/<id>/`, `thumbs/<id>.jpg`, the argument to
  `journey.download/open/delete` — is `catalog.key = "<set>__<language>__<id>"`, e.g.
  `cloud__en__2026-11-28`. Pass a bare date and `catalog.find` resolves it only when it is
  unambiguous; across two sets it returns nil on purpose. `paths.lua` needs no nesting because the
  key is flat.
* **A popover needs the page's native views hidden.** The latest page's web/video surfaces are native
  views, so they draw above every Corona object — including the header's settings sheet and language
  menu (the sheet was there, behind the movie). `header.render{ onModal = … }` tells the page when a
  popover is up; `journeyLatest` sets `isVisible = false` on both layer objects and back to `true` on
  close. The archive has no page-level native view, so it passes nothing.
* **`ui.sets.shown` is a map, not a list.** `setShown()` writes `{ id = true }` and an empty map means
  "show every set", so never ask it for `#shown` — Lua's length operator is 0 for a string-keyed
  table, which silently turned "hide one set" into "show all" until `next(shown) == nil` replaced it.

## 25. Re-binding a live layer needs the prefix, and UPDATE used to be a dead button — `fixed`

Three faults found while shooting the user guide, all with the same shape: the code looked right
because the *first* paint was right.

* **`layers.rebind` requested `journey.html`, not `journeys/<id>/journey.html`.** A fresh `create`
  goes through `native_dir`, which swaps `UI.props.wwwDir` for `baseDir` and prepends `dirPrefix`. A
  live `obj:request` / `obj:load` bypasses that swap, so the web view kept showing the *previous* page
  and the movie stayed blank. The prefix has to be concatenated by hand: `(src.dirPrefix or "") ..
  src.html`.
* **`download enqueue` refused a `stale` record** as `already_complete`, so the `UPDATE` badge did
  nothing. `stale` has a direct `download` edge, not `queued`; the queue path now applies `stale` and
  skips the queue flag for that one case.
* **Progress was set to 1 after every role.** The 1 KB `meta.json` of a 34 MB journey made the row read
  `100%` for the whole transfer. This build never emits a `network.download` progress phase
  (§18), so the honest number is committed bytes / declared bytes, floored at 1% (0% reads as stuck).
* **A common component does not get the page's `onOrientation`.** The archive stayed portrait-wide
  inside an 812×375 content (`center:orientation landscapeRight`, no repaint) until it listened on
  `Runtime` itself. Every rect is derived from `ui.plate()`, so one repaint is the whole relayout.
  Likewise the archive's footer has to be suppressed while the viewer owns the strip (`viewer.isOpen`),
  or a rotation repaint paints `2 journeys · …` back over the viewer's chips.
* **A hidden native surface came back on page exit.** `header.reset()` ran `onModal(false)`, which
  turned the latest page's web/video back on *after* the page had hidden them, so a white slab leaked
  onto the archive. The callback now only ever shows them while the page is the visible one
  (`state_visible`).

## 26. The store's background is the exported page's 480×320 rect — `fixed`

**Symptom.** In landscape the archive (and the latest page's margins) sat on **black**: the page's
`bg` layer is authored as a `1920/4 × 1280/4` (480×320) rect, which covers a portrait plate and
nothing else. On the archive the rows extended past it onto black.

**Fix.** `fitPageBackground(UI)` in both components resizes and recolours `UI.sceneGroup.bg` to
`ui.viewport()` (the actual content area, cream `#F9F6F1`) on every build and orientation. The page
file stays exporter output.

Two more traps found with it:

* **`ui.viewport()` returns `w, h, x, y`, not `x, y, w, h`.** Destructuring it as a rect made a
  812-wide fill land at `x=375` with size `0×0` — an invisible backdrop, which is exactly what the
  viewer's white band between `VIDEO` and `CLOSE` was.
* **A full-bleed fill drawn by a later component covers the page's chips.** The FULL chips are placed
  by `pageLayout` before the store's component builds, so a paper rect in that component's group sits
  *above* them. Insert it at the back of the stage (`stage:insert(1, paper)`) — or, better, paint the
  page's own `bg` (above).
* The exported `bg` layer also bakes a **debug label with the page name** at y≈0. Portrait hides it
  under the notch; landscape does not. `fitPageBackground` hides any text child equal to `UI.page`.

---

## 27. A native video that reached its end stays there, and `play()` does not restart it — `worked around`

**Symptom.** After a journey's MP4 ran out, STORY → VIDEO returned the movie at its last frame with
the transport offering `PLAY`; pressing it did nothing — no playback, and no `"ended"` event either
(the log had no `transport ended` after the press).

**Why.** A surface is parked, not destroyed (`§19`), so the same `native.newVideo` object survives a
STORY↔VIDEO round trip and comes back at the end of its stream. `play()` on a player that is already
at EOF does not rewind or re-fire `"ended"`, so a transport that trusts its own `playing` flag tells
the user something false.

**Workaround.** `viewer.lua` reads the clock, not its own memory: `syncClock` runs on `"ready"` *and*
at build time (a reused movie object never fires `"ready"` again) and marks the transport ended when
`currentTime >= totalTime - 0.25`. The bar then shows `REPLAY` at 100 %, and `REPLAY` seeks to 0 and
plays — the one restart path the plugin honours after `"ended"`.

Measured on the iPhone 6 skin, 2026-12-03: `gate-7-transport-paused.png` (paused at `0:04 / 1:27`)
and `gate-7-transport-ended.png` (`REPLAY`, `1:27 / 1:27`) in `docs/evidence/journey-store/`.

The transport's own rules — one `enterFrame` listener, `totalTime == 0` until `"ready"`, the knob
suppressed while the finger is down, no listener left after `close` — are asserted headlessly in
`tests/viewer_spec.lua` (`lua tests/run.lua`), because the Simulator delivers no synthetic taps
(`§19`) and a screenshot cannot count listeners.

---

## 28. `kwiksher.com` is not a Cloudflare zone, so the Worker has no custom domain — `worked around`

**Symptom.** `AD-16` ships a custom domain (`journeys.kwiksher.com`, stage on
`journeys.stage.kwiksher.com`) as part of the app's contract. Asking wrangler to create one fails,
because a Worker custom domain needs the **zone** in the same account.

**Measured** (2026-12-05, the account wrangler is logged into):

```
zones in the account          : (none)
workers.dev subdomain         : kwiksher
buckets                       : journey-media, journey-media-stage
```

DNS for `kwiksher.com` lives with the site, not on Cloudflare, so *no* hostname under it can be a
Worker route today — the stage subdomain is not a special case.

**What was done.** `OQ-9`'s fallback, explicitly: both targets ship on `*.workers.dev`, and
`custom/config/env/{stage,prod}.lua` name those hosts:

```
stage       https://journey-api-stage.kwiksher.workers.dev/v1
production  https://journey-api.kwiksher.workers.dev/v1
```

`Server/journey-api` therefore has no `routes` block. The cost is real and should be a decision, not
an accident: `apiBase` is baked into the binary, so moving to a custom domain later is an app
release, which is the one thing `AD-16` existed to avoid.

**Upgrade path, if the host should become a domain.** Add `journeys.kwiksher.com` as its own zone in
Cloudflare and delegate it at the DNS host with NS records for `journeys`; the rest of `kwiksher.com`
never moves. Then `journeys.kwiksher.com` (and `stage.journeys.kwiksher.com`) are ordinary custom
domains and `routes` can be added to `wrangler.toml`.

**Deployed stage, same day** — `journey-api-stage`, version `794db940`, with the
`fixtures/en/2026-01-01` journey in `journey-media-stage`:

```
GET /v1/catalog                                 200  etag: "b38fae44…"  cache-control: no-cache
GET /v1/catalog  (If-None-Match: that etag)    304
GET /v1/thumbs/fixtures/en/2026-01-01.jpg      200  image/jpeg
GET /v1/journeys/fixtures/en/2026-01-01/journey.mp4   403   (no ?t=)
```

`SIGNING_SECRET` was **not** set at that point, which is the point of failing closed: without the
key every media request is `403`, including a correctly addressed one. Setting it is the last step
before the stage app can download.

**The bucket now carries the real journeys, not the smoke tests** (2026-12-05). `journey-media-stage`
holds the `cloud` set only — `2026-11-28` (34.0 MB, 1:27, the latest and therefore free) and
`2026-11-24` (33.7 MB, 1:31, paid) — both produced from this project's own recorded sessions in
`fixtures/sessions/`. Everything under `fixtures/` and the `cloud/en/2026-12-05` smoke test were
deleted from the bucket, the catalog republished, and the Simulator's demo downloads removed through
`journey().delete` so the device matches the store: `latest` renders *cloud-sandbox, almost ready for
the beta*, the archive lists both rows (`UPDATE` on the latest, `LOCKED` on 2026-11-24 — the paywall
doing its job), evidence `stage-latest-real-journey.png` and `stage-archive-real-journeys.png`.

`devTokens` is empty again until the two real ids are minted (`Scripts/stage_token.py --id
2026-11-24 --id 2026-11-28`); the tokens for the deleted ids were removed rather than left to rot.
They are **not** committed: the tokens are per-deployment tickets, so they live in the gitignored
`custom/config/env/stage_tokens.lua`, which `stage.lua` loads when it exists and which
`Scripts/stage_token.py` writes. A checkout without it simply carries none, and media downloads 403
until the file is minted on that machine.

**The stage loop, end to end** (2026-12-05, same Worker, `SIGNING_SECRET` set, one static stage token
per journey). A fixture published as `cloud/en/2026-12-05`, uploaded to `journey-media-stage`, and
downloaded by the app with `env.target = "stage"`:

```
boot              target=stage provider=polar mediaToken=true
catalog=fetched   sets=2 journeys=2
fetch start       id=cloud__en__2026-12-05 role=meta  url=…/journeys/cloud/en/2026-12-05/meta.json
dl phase=ended    status=200 transferred=839
commit            role=meta  bytes=839    verified=true
commit            role=html  bytes=1054   verified=true
commit            role=mp4   bytes=17071  verified=true   progress=100%
fsm               verifying --ok--> complete
thumb             id=cloud__en__2026-12-05 ok
```

No `403`, so the client attached `?t=` — the logged URL is the one *before* the token is appended
(`remote.with_token` adds it at transfer time), which is also why the log never leaks it. Screenshot at the
time: `stage-archive-downloaded.png` (removed with the smoke-test journey).

The token is per journey because the Worker compares `sub` to the id in the path: `stage.lua` carries
a `devTokens` table keyed by the **path** id (`2026-12-05`), not the namespaced record key
(`cloud__en__2026-12-05`) the app stores locally — `downloader.lua` derives the former from the
catalog path, and `tests/config_spec.lua` pins that distinction.

---

## 29. The last role of a download walked on into a nil blackboard — `fixed`

**Symptom.** The first HTML-only journey (a daily journal, which has a `html` role and no `mp4`)
finished its transfer and then threw:

```
download id=journal__en__2026-12-05 result=complete note=complete
ERROR: Runtime error .../custom/journey/downloader.lua:393: attempt to index field 'bb' (a nil value)
  stack traceback:
    downloader.lua:393: in function '_tick'
    downloader.lua:238: in function 'onDone'
```

**Cause.** `_tick` runs the procedure, then re-reads `self.bb.__again`. The tick that *finishes* a
transfer calls `_finish`, which clears `self.tree` and `self.bb` — and that tick is still inside the
callback that triggered it, so the loop resumed on nil. The finishing role is normally `mp4`; a
journey without one finishes on `html`, which is why HTML-only content surfaced it first.

**Fix.** Re-check both handles after `bt.tick` and return before touching `self.bb`:

```lua
local status = bt.tick(self.tree, self.bb)
self.ticking = false
if not (self.tree and self.bb) then return end   -- the tick that finished the transfer
if self.bb.__again then …
```

**Same run, the layout side.** An HTML-only journey has no movie, so
`layers.slotRects()` returns no `video` slot, `slotLayout` leaves the authored placeholder alone,
`bind` marks the video layer's `create` to be skipped (otherwise `layer_video` logs
`ERROR: video file not found` and the store's zero-error gate fails), the web slot takes the union of
both rects, and `pageLayout` arms one FULL chip instead of two. `layers.rebind` hides the live movie
when a set switch lands on an HTML-only journey. Verified on the 590x960 skin: `latest` for the
`journal` set renders *Daily journal · 2026-12-05* with one `FULL` chip, no video slot, 0 errors —
evidence `docs/evidence/journey-store/journal-latest-html-only.png`.

---

## 30. A device build compiles every `.lua` in the project, `excludeFiles` or not — `worked around`

Still needed: `Scripts/device_build.sh prepare` before every device build, `restore` after.

**Symptom.** Build → iOS stops on the first file it cannot compile:

```
ERROR: Could not complete build because there were compile errors in Lua file:
  …/Solar2D/lua_modules/kwiksher/resources/template/pageX.lua
```

`build.settings` already carried `excludeFiles { all = { "lua_modules/kwiksher/resources/template/*" } }`,
which is why the failure looked like a bad pattern.

**Cause.** It is not the pattern. `excludeFiles` is only turned into `rsync --exclude` flags by the
copy script (`corona/platform/resources/iPhonePackageApp.lua`, `getCopyResourcesScript`), so it decides
what lands in the bundle. The compile step is `CompileScriptsInDirectory` in
`corona/platform/shared/Rtt_PlatformAppPackager.cpp`: it walks the project directory, compiles **every**
`*.lua` it finds, and skips exactly one kind of entry — a name that starts with `.`:

```c
// Skip files/directories that start with a '.' period.
if ('.' == filename[0]) { continue; }
```

The plugin ships two trees that should never be compiled: `kwiksher/resources/template/` (130 Mustache
templates named `*.lua`, not valid Lua) and `kwiksher/kwik.bytecode.bak/` (387 files of Lua 5.1 bytecode
named `*.lua` — loadable by this build's Lua 5.1, so not fatal, but dead weight). Both are install
artifacts; nothing at runtime reads either. The `kwik` CLI reads `resources/template` at *authoring*
time (`kwik page|layer|command add`), so it has to come back afterwards.

Plugin `20261205-2026` drops `kwik.bytecode.bak` from the release, so on current installs only the
templates are left — 65 of the 130 `*.lua` under `resources/template` are not parseable Lua (the rest
are Mustache inside comments and compile by accident), and `pageX.lua` is the first file the walk
reaches. `Scripts/device_build.sh` still handles both trees and reports the missing one as `ABSENT`.

**Workaround.** `Scripts/device_build.sh prepare|restore|status|verify` renames both trees to dot-names
(`resources/.template`, `.kwik.bytecode.bak`) — the one thing the compiler skips — and the two dot
paths were added to `excludeFiles` so the hidden copies stay out of a live build's bundle. After a
build, `Scripts/device_build.sh restore` (also needed before `kwik install`/`update`, which put the
original names back anyway).

`Scripts/device_build.sh verify` is the check that `prepare` did its job: `Scripts/lua_syntax_check.py`
walks exactly what the packager's walk reaches (every `*.lua` whose path has no dot-prefixed component),
parses each one with `luaparser` and fails on the ones that are not Lua. Measured 2026-12-06 in this
checkout: 779 compiler-visible `*.lua` before `prepare`, 65 of them not Lua (all under
`lua_modules/kwiksher/resources/template/`); 649 after, 389 of those 5.1 bytecode, zero failures. The
old `luac -p` verdict on macOS agrees (the two bytecode files `kwik.lua` / `metadata.lua` are 5.1
bytecode, which this Solar2D's Lua 5.1 loads).

**The real fix** belongs upstream, in one of two places: let `CompileScriptsInDirectory` honour
`excludeFiles`, or ship the templates as `*.lua.tmpl` in the plugin release. The second was implemented
and then **refused by the operator on 2026-12-05** (Kwik-Dev/kwik5-plugin#40), so the project-side
`prepare|restore` stays the accepted fix until Solar2D itself changes.

---

## 31. A device bundle ships *flattened* modules, so `require("kwiksher.kwik")` cannot find itself — `fixed in the app`

**Symptom.** The app starts on an iPad and dies with `module 'kwiksher.kwik' not found`, while the same
code runs in the Simulator.

**Two causes, and the first one hides the second.**

*1. The build that reached the iPad shipped no Lua at all.* A device build of this project left
`~/Desktop/Kwik-Dev Journey.app` with 509 PNGs, 63 JSON files, 41 `.tmplt` — and **zero** `.lua` and
**zero** `.lu`. That is what a build that aborted in `CompileScriptsInDirectory` (§30) leaves behind:
the rsync copy step ran with its hardcoded `--exclude='**/*.lua'`, the compiler never produced a single
`.lu`, and the app has nothing to run.

**Measured on the built app** (2026-12-05, the `.app` the iPad ran): the scripts are not loose files at
all. A device build compiles them into **one packed archive**, `resource.corona-archive` (4.2 MB,
magic `rac\x01`), whose entry names are the flattened module names:

```
main.lu                    env.lu
lua_modules.kwiksher.kwik.lu
lua_modules.kwiksher.kwik.components.kwik.layer_video.lu
custom.journey.lu          custom.journey.providers.apple.lu
```

So `io.open` / `loadfile` can never reach a module — the first attempt at this fix used exactly that,
and the shim's own string constants are visible inside the archive, i.e. the build *did* include it and
it still could not work. The retry has to be a `require` of the prefixed name, which then has to stop
the plugin's loader from re-prefixing what it gets back.

*2. Even a successful build puts the plugin's modules where nothing looks.* The packager compiles each
script and **flattens its directory into the file name** (`Rtt_PlatformAppPackager.cpp`,
`CompileScriptsInDirectory`): `lua_modules/kwiksher/kwik.lua` becomes `lua_modules.kwiksher.kwik.lu` at
the bundle root. The runtime's loader (`Archive::ResourceLoader`) resolves a require name as
`<name>.lu`, and `env.lua`'s `package.path` only knows the *source* layout
(`…/lua_modules/?.lua`). So `require("kwiksher.kwik")` asks for `kwiksher.kwik.lu` and
`lua_modules/kwiksher/kwik.lu`; the file is `lua_modules.kwiksher.kwik.lu`. Confirmed in the log by the
runtime's own probe:

```
WARNING: Cannot create path for resource file 'lua_modules/kwiksher.kwik.env.lu'.
WARNING: Cannot create path for resource file 'lua_modules.kwiksher.kwik.env.lu'.
```

**Fix (2).** `Solar2D/env.lua` appends one loader at the *end* of the chain, so it is consulted only
after every normal loader has failed (in the Simulator it never runs). For names in the plugin's
namespace (`kwiksher.…`) it retries `require("lua_modules." .. name)`, which the archive resolves to
`lua_modules.<name>.lu`. Two guards keep that finite:

* only `kwiksher.*` names are rewritten. Project modules (`custom.journey`, `env`, `App.…`) already
  resolve from the archive under their own name, and prefixing them is what made an earlier attempt
  grow without bound — the plugin rewrites `custom.journey` into `kwiksher.kwik.custom.journey`, ours
  prefixed that, the plugin prefixed again: **74 578 iterations** of a growing module name in ten
  seconds, with no window ever opening;
* never rewrite a name that is already prefixed, and give up beyond 80 characters.

The plugin's `kwikGlobal.ROOT` is a hardcoded string (`kwiksher.kwik.`), not something derived from the
chunk name, so loading a module under the prefixed name does not change the paths it uses internally —
which is why this can work at all.

**Verified on an iPad Pro (11-inch, 4th gen), 2026-12-05** — the app launches into the store. The
whole chain, in the order each cause hid the next one:

1. **the build never compiled** — `resources/template/*.lua` are Mustache (§30), so the `.app` that
   reached the iPad had **no Lua at all** and its error said nothing about the real problem;
2. **a device bundle is an archive**, not a file tree: script names are flattened
   (`lua_modules.kwiksher.kwik.lu`) and resolved as `<require name>.lu` (§31);
3. **the fix has to be installed in the right phase** — `stores` is required at *module* load, so a
   loader installed from `boot()` arrives one require too late (§31b);
4. **the plugin replaces `_G.require`** with a wrapper that renames modules into its own namespace,
   so a fallback built on the global `require` is rewritten instead of resolved — the genuine function
   has to be captured in `env.lua`, which runs before the plugin loads;
5. **the app has its own copy of nanostores**, patched (§16); a mapping that resolved the plugin's
   unpatched `lua_modules/nanostores` instead would have dropped the patch silently;
6. **the diagnostics were invisible** — `print` is buffered and the app dies before the buffer flushes,
   so `io.stderr` is what actually reaches a device console.

What a device build now needs is two steps, not one: `Scripts/device_build.sh prepare` before the
build (the plugin still ships `*.lua` templates), and `restore` afterwards for the `kwik` authoring
commands. The loaders stay: they are inert in the Simulator, bounded to twenty diagnostic lines, and
`Scripts/archive_audit.py` answers "will this build resolve every require" in a second.

**31b. The vendor loader arrived one require too late.** The first device build with the loader still
failed on `nanostores`:

```
resource (nanostores.lu) does not exist in archive
    no file '…/Kwik-Dev Journey.appcustom/journey/vendor/nanostores.lua'
```

`custom/journey.lua` required `custom.journey.stores` at **module load**, and `stores.lua` requires
`nanostores` at *its* module load — so the loader installed inside `boot()` was registered after the
require that needed it. It is now installed at module scope, above the first `require`, which is where a
dependency that loads with the module has to be resolved. The same error also shows the separator bug:
`pathForFile("")` has no trailing `/` on a device, so `resourceRoot .. "custom/journey/vendor/?.lua"`
produced `…Journey.appcustom/…`; the entry spells the separator out now.

Lesson worth keeping: a device-only failure has to be fixed at the same *phase* as the code that
triggers it. Module-load requires cannot be repaired from `boot()`.

---

## 32. A 403 is not a failed transfer; the store blamed a rename — `fixed` in the client, `open` on the Worker

Reported from the iPad beta: pressing DOWNLOAD on the first archive card failed instantly.

**Evidence.** The device's own `index.json` (pulled with
`xcrun devicectl device copy from --domain-type appDataContainer`) is the first honest witness — the
ledger already knew the reason was wrong:

```json
"downloads": { "cloud__en__2026-11-28": { "status": "failed", "lastError": "commit", "files": [] } }
```

`commit` is the note `remote.download` gives up with when `os.rename` cannot find the `.part` file.
There was no `.part` file because there had never been a transfer. Reproduced on the Simulator with
the archive's own drive hook (`env.journeyAutoNav = "archive"`, `env.journeyAutoArchive = "download"`):

```
[journey] fetch start id=2026-11-28 role=meta url=https://journey-api-stage.kwiksher.workers.dev/v1/journeys/cloud/en/2026-11-28/meta.json
[journey] dl phase=ended status=403 error=false transferred=9 total=nil
[journey] fetch id=2026-11-28 role=meta failed note=commit err=…/Application Support/dl-2026-11-28-meta.part: No such file or directory / open failed: dl-2026-11-28-meta.part
```

Three separate faults, in the order they bit:

1. **`network.download` does not flag an HTTP error status.** A 403 arrives as `phase=ended`,
   `isError=false`, `total=nil`, with the 9-byte body `forbidden` written nowhere. The `ended` branch
   only guarded on `isError` and on a non-nil `total`, so the 403 fell through to the commit, which
   then failed on a missing file — and *that* is what `lastError` recorded. Now `remote.download`
   reads `event.status` first: a 4xx is `note=http` plus `terminal=true` (no retry — it cost three
   requests and 8 s of delays), 408/429 and 5xx stay `network`, and `lastError` reads `http 403`.
2. **The device log was reachable, but not through the command I reached for first.** `print` on iOS
   goes to `NSLog`, so every `[journey] …` line is in the unified log all along:

   ```
   $ uvx --from pymobiledevice3 pymobiledevice3 syslog live --udid <udid> | grep -F '[journey]'
   19:08:18  Kwik-Dev Journey{…}  <NOTICE>: [journey] boot schema=1 entries=0 entitled=true catalog=pending journeys=6 target=stage provider=apple mediaToken=true
   19:08:18  Kwik-Dev Journey{…}  <NOTICE>: [journey] store provider=apple debug=true
   ```

   `xcrun devicectl device process launch --console` shows only what the Lua *loader* writes to
   `io.stderr` — never a `print` — and `log collect --device` needs root. The unprivileged reader is
   the one above (Console.app's own device view shows the same stream).
3. **The stage Worker rejects every media token it is given**, so the 403 is not a client bug and no
   build can download until it is fixed:

   ```
   $ curl -r 0-0 '…/v1/journeys/cloud/en/2026-11-28/meta.json?t=<the token stage_tokens.lua ships>'
   forbidden                     # 403; …/v1/thumbs/cloud/en/2026-11-28.jpg answers 206, so the bucket is fine
   $ npx wrangler deployments list --env stage
   Created: 2026-12-05T06:07:40Z   Source: Secret Change     # …the SIGNING_SECRET was rotated
   ```

   The tokens in `Solar2D/custom/config/env/stage_tokens.lua` were minted at 15:07 JST *from*
   `.env.stage`, whose mtime is 14:06 JST — i.e. from the secret that the 15:07:40Z rotation
   replaced. `Scripts/stage_token.py --check --secret-from .env.stage` is the one-line way to prove
   which side is stale; re-mint after the rotation, or put the local secret back on the Worker with
   `wrangler secret put SIGNING_SECRET --env stage`. A rotated signing secret invalidates every
   token already inside an installed build, which is the reason `stage.lua` says so in a comment —
   this is what that comment looks like when it happens.

**Verdict.** The client half is fixed and covered headless (`tests/remote_spec.lua`: 403 → `http`
and no commit, 429/500 → retryable, a complete transfer → one rename). The server half is a
deployment step, not code: until the secret and the shipped tokens agree, `lastError` now says
`http 403` instead of blaming a rename — and that is exactly what the device reported after the fix
and after a re-mint that did not also move the Worker's secret:

```json
"cloud__en__2026-11-28": { "status": "failed", "lastError": "http 403", "files": [] }
```

`npx wrangler deployments list --env stage` is the check: re-minting tokens (which only needs
`.env.stage`) leaves the version list unchanged, so a `Secret Change` entry *after* the mint is the
proof that the Worker is signing with the same key. No new entry = the downloads still 403.

---

## 33. A successful purchase left the card LOCKED — `fixed`

The second half of the same beta session: tap a LOCKED card → the paywall's UNLOCK → `iap_badger`'s
debug dialog → *Successful* → the purchase lands, and the card keeps saying LOCKED.

**Evidence.** Everything the store wrote was correct — the gate opened, the cache was updated, the
inventory survived a relaunch:

```
index.json  "entitlement": { "state": "GRANTED", "active": true, "provider": "apple", … }
[journey]   store provider=apple debug=true
[journey]   store FAKING PURCHASES on a device (storeDebug) — a beta build only, never an App Store one
[journey]   boot schema=1 entries=0 entitled=true … provider=apple mediaToken=true
[journey]   header bar sets=2 active=cloud lang=en new=true locked=false     ← even the header agrees
```

Yet `badgeText(row)` kept returning `"LOCKED"`, i.e. `catalog.rows` was still being handed
`entitled = false`.

**Cause.** The lock state is a *row option in `stores`*, not something the gate can change:
`catalog.rows(index, { entitled = … })` (`catalog.lua:360`). The archive's handler was

```lua
gate:onChange(function(active, reason) … M.refresh() end)
```

and `M.refresh()` only re-reads `journey().rows()` — the rows the store had already computed with
`options.entitled = false` at boot. The store has `setEntitled()` for exactly this (`stores_spec`
even asserts "entitlement flips every locked row at once"), but nothing on the purchase path called
it, so the repaint repainted the same chip. The gate was open and the grid did not know.

**Fix.** The archive's `onChange` now tells the store before it repaints:

```lua
journey().stores():setEntitled(active == true)   -- recompute rows, publish them
M.refresh()                                      -- paint (also covers "before any subscription")
```

**Verdict.** Fixed in `custom/components/journeyArchive.lua`. The rule to keep: a component may own a
*view* of the data, never the data — a purchase that the gate accepted must reach the store that
computed the lock, and only then the screen.

---

## 34. The paywall came back after the unlock — `fixed`

Third report from the same beta session: UNLOCK → *Successful* → the card correctly flipped to
DOWNLOAD, but the paywall sheet stayed on screen.

**Cause.** `paywall()` builds its sheet inside the store's price callback:

```lua
gate:price(function(price) modal("JOURNEY ARCHIVE", text, { … }) end)
```

and `iap_badger` answers that callback from a **timer**, not from the tap — in debug mode
`loadProducts` fakes the store with `timer.performWithDelay(2500, …)` (`iap_badger.lua:2175`). So
between the tap on a LOCKED card and the sheet there are two and a half seconds of nothing, which
invites a second tap; each tap is its own price request, and nothing tied a late answer to the sheet
that asked for it. `modal()` closes the previous sheet before drawing, so a duplicate is invisible
*while it arrives early* — but an answer that lands after the purchase re-created the paywall over an
archive that had just been unlocked. The sheet also outlived the purchase it started, because only
the chip handler's `closeModal()` ever dismissed it.

**Fix** (`custom/components/journeyArchive.lua`):

* every `closeModal()` bumps `paywallSeq`, and the price callback returns early when its sequence is
  stale or when the gate is already open — a late answer cannot resurrect the sheet;
* `paywall()` returns immediately when `journey():entitled()`, and its purchase/restore callbacks
  call `closeModal()` on success;
* the `gate:onChange` handler closes the sheet on a grant too, so a restore from the paywall behaves
  the same way.

**Verdict.** Fixed. The 2.5 s dead tap (a debug-mode fake, but a real store round-trip on device) is
still there: the sheet waits for the price rather than opening with the neutral label first
(`R-43` allows both). That is a UI decision, not a bug, and it is not what this entry fixed.

---

## 35. Decided: the template rename stays, and no template is renamed — `closed by decision`

After §30's workaround had been in use for a full device build (bundle `2026.12.51020`, iPad, one journey
downloaded and one fake purchase unlocked), a parallel session proposed removing the workaround by
renaming the plugin's 76 Mustache templates to `*.lua.tmpl` (plus a resolver in the CLI and in the
plugin, and the same change in the project template). The operator refused it — the reason is the
rename itself, not the reasoning behind it — and chose to keep what is in this repo:

```
Scripts/device_build.sh prepare     # resources/template -> .template, kwik.bytecode.bak -> .kwik.bytecode.bak
Build in the Simulator
Scripts/device_build.sh restore     # before authoring (kwik page/layer/command) or committing
Scripts/device_build.sh status      # HIDDEN / VISIBLE ("a build will fail here") / ABSENT
```

The cost is awareness, not code: a developer has to know the step exists. `status` is what makes that
checkable rather than remembered, and `prepare`/`restore` are idempotent (`already hidden` / `already in
place` / `missing — run: kwik install`), so running one twice is harmless. `env.lua`'s `setPlugin()`
keeps doing the same rename by mode for the Simulator (development un-hides, production hides), which is
why a production-mode run leaves the tree hidden without anyone asking.

Two facts from that review worth keeping:

* Those 53 `*.lua` files under `resources/template` are read by **the editor**, through a *dynamically
  built* require name (`kwik5-plugin/kwik/editor/util.lua:695`: `"template.components.pageX." .. class
  .. ".defaults." .. class`) — which is why no literal `require("…template…")` exists anywhere, in the
  plugin or in this project, and why hiding the tree cannot break a shipped build. `env.mode =
  "production"` is what makes that true for the device.
* A single `*` does not cross a separator in the `rsync --exclude` pattern `excludeFiles` becomes, so
  the `lua_modules/kwiksher/resources/template/*` entry never excluded nested templates; the copy
  step's hardcoded `--exclude='**/*.lua'` masked it. Moot while the tree is hidden (the dot entry does
  the excluding), and the pattern is `**` now, so the belt-and-braces entry matches what it names.

The refused work is parked, not deleted: `kwik-dev-journey fix/device-build-without-rename @ a418be3`,
`kwik5-plugin fix/template-extension @ 9f4e1aa`, `kwik5-CLI fix/template-resolver @ 8c7edb3`,
`kwik5-project-template fix/env-device-requires @ 023d9cf`. It is the path back **if Solar2D ever makes
the packager skip non-Lua or honour `excludeFiles` at compile time** — that route removes the rename with
no template renaming at all, and it is the only one this decision leaves open.

---

## 36. Android: a packed build has no resource *directory*, and cannot read `.mp4`/`.html` from one — `fixed`

First Android device build of this book (Galaxy A25 5G, Android 16 / API 36, Solar2D 3.0.0 build 2026).
Four separate walls, in the order the app hit them; the first two are the app's own code, the last two
are platform rules that had to be routed around.

**36a. `system.pathForFile("", system.ResourceDirectory)` is nil on Android.** On iOS and in the
Simulator it returns a path; on Android there is no literal resource directory — the files live inside
the APK — so the empty-name form returns nil and `resourcePath .. "/lua_modules/?.lua"` died at boot:

```
ERROR: Runtime error
…/Solar2D/env.lua:13: attempt to concatenate local 'resourcePath' (a nil value)
…/Solar2D/main.lua:1: in main chunk
```

Fixed in `env.lua` (and the same unguarded copy in `custom/journey.lua:119`, plus the dead
`behaviorTree` branch in `main.lua`). The documented form that avoids the question entirely is
`pathForFile(nil, baseDir)` — "returns the directory path without checking if the file exists"
(`pathForFile` docs) — which the staging module below uses.

**36b. `env.setPlugin()` returned `false` on a packed build, so nothing booted.** Its check is
`lfs.chdir(lua_modules/kwiksher/kwik/)`, which cannot succeed inside an APK, so it took the
"kwik is not installed" branch — a desktop installer alert, then `return false`, and `main.lua` ends at
`if env.setPlugin(env.mode) then … end`. iOS escaped this because its device build has loose files.
Fixed by returning `true` on a non-simulator build: the archive loaders in `env.lua` resolve
`kwiksher.kwik` from the packed name, which is what a device build actually needs.

**36c. A bundled `.mp4` or `.html` cannot be read from the bundle on Android.** `native.newVideo` and
`native.newWebView` are file-I/O consumers, and Android's ban list is explicit (guide: *readWriteFiles*
→ "Android File Restrictions"): `.html`, `.htm`, `.3gp`, `.lua`, `.m4v`, `.mp4`, `.png`, `.jpg`,
`.ttf`. The symptom is `ERROR: video file not found : App/journey/assets/videos/journey-cloud-sandbox.mp4`,
and both slots of the `latest` page showed `0 B`.

The documented workaround, now in the app: ship the bytes under a name the I/O layer *will* open — the
`*.txt` twin — and copy them out on first run. `Scripts/device_build.sh twins` makes
`journey-cloud-sandbox.mp4.txt` / `.html.txt` (gitignored build artefacts); `build.settings` drops the
originals from an Android bundle and the twins from an iOS one; `custom/journey/bundled_media.lua`
copies them once into `embedded/{videos,www}/` under Application Support, in 64 KB chunks, verifying
the byte count and deleting a short copy. `custom/journey/layers.lua` binds those two slots to the copy
(`placement()` per slot) while leaving the authored `url` alone.

**36d. Android 30+ ships `WebView.setAllowFileAccess = false`, so *any* local page fails.**
With 36c done the movie played (`MediaPlayer-JNI: getVideoWidth: 1920`) but the WebView answered

```
Webpage not available
file:///data/user/0/com.kwiksher.kwikdevJourney/app_support/embedded/www/journey-cloud-sandbox.html
net::ERR_ACCESS_DENIED
```

— not a path problem: the same happens to any app-private file, and to a downloaded journey's
`journeys/<id>/journey.html`. The fix is the forum's (`Access Denied on Android for WebView`):
`webView:setNativeProperty("setAllowFileAccess", true)` — **colon, not dot**. `native_dir.lua`'s
`allowLocalPage()` applies it to every wrapped `layer_web` create on Android and re-issues the load
`create` had already failed (`native_dir: local page access property=true reload=true`). Desktop builds
are skipped: the key does not exist there, which is why the forum user saw a warning in the Simulator.

Verified end to end on the A25: header (`sets=2 active=cloud`), `catalog=fetched sets=2 journeys=6`,
movie playing its first frame, report rendered in the web slot, `EMBEDDED` badge.

**36e. The LOCKED button did nothing: `iap_badger` needs the Google billing plugin even when purchases
are faked.** `pickProvider()` routes a real store build to the `apple` provider — one `iap_badger`
façade over Apple/Google/Amazon, chosen by `targetAppStore` — and on the phone that init died with

```
[journey] entitlement: apple init failed: module 'plugin.google.iap.billing.v2' not found:
          resource (plugin.google.iap.billing.v2.lu) does not exist in archive
```

because `build.settings` still had that plugin **commented out** (the template default, `OQ-6`). The
provider then answered every tap with nothing: `providers/apple.lua`'s `purchase()` began with
`if not iap then return end` — no callback, no log, no paywall, no iap_badger debug alert. Fixed by
enabling `plugin.google.iap.billing.v2` (`supportedPlatforms = { android = true }`) plus
`com.android.vending.BILLING`, and by making `purchase()`/`restore()` say when `iap` is missing instead
of returning silently. `storeDebug = true` still fakes the grant — the plugin is what makes the
*facade* initialise, not what makes the purchase real.

**36f. The full-screen viewer owned a second web view that never got the flag.** `viewer.lua` creates
its own `native.newWebView` for `journeys/<id>/journey.html` — the report a *downloaded* journey opens
— so 36d's fix in the `layer_web` wrapper did not reach it: the page stopped at `ERR_ACCESS_DENIED`
while the movie beside it played. The flag now lives in `custom/journey/web_access.lua`, used by both
`native_dir.lua` (the layer class, which can only set it *after* its own load and re-requests) and
`viewer.lua` (which sets it before the first request).

Verified on the A25 after those two fixes (build 2026, plugin in the APK, `storeDebug = true`):

```
[journey] store provider=apple debug=true          ← iap_badger initialised (plugin loaded by reflection)
[journey] web_access: local page allowed url=journeys/cloud__en__2026-11-28/journey.html
Purchasing com.kwiksher.kwik5.journey.archive      ← the LOCKED tap now reaches iap_badger
[journey] entitlement provider=apple active=true reason=purchase
[journey] archive-ui entitlement active=true reason=purchase — repainting without a rebuild
```

The viewer draws the downloaded report (headline, body, the stat cards, STORY/VIDEO/CLOSE) and the
archive unlocks after the faked purchase. No `ERR_ACCESS_DENIED`, no "plugin … not found".

**Since plugin `20261207-1315` this file is the *record*, not the fix.** The staging, the WebView flag
and the scaffolded `env.lua` now live in the plugin (kwik5-plugin#41): `lib/media_staging.resolve()`
does the twin copy, `layer_web`/`layer_video` call it, and `resources/template/env.lua` carries the
guards for projects created from now on. This project therefore dropped
`custom/journey/bundled_media.lua` and its binding code, and keeps only:

* `custom/journey/web_access.lua` — `viewer.lua` builds its own `native.newWebView`, which the plugin's
  `layer_web` cannot reach (that is the report a downloaded journey opens);
* the `env.lua` / `main.lua` guards — `kwik update` writes `lua_modules` and skins, never an existing
  project's `env.lua`, so the 36a/36b crash is fixed in *this* file for *this* project;
* `Scripts/device_build.sh twins` + the `build.settings` exclusions — the plugin's resolver reads
  `X.mp4.txt` from the bundle, so the twins are still the build contract.

Do not re-add a project-side staging copy: with both present the layer's web view loads twice per
create (the wrapper re-requests after the plugin already loaded) and the logic can drift.

Still open on Android, both cosmetic: the slot chips read `VIDEO · 0 B` / `WEB · journey.html · 0 B`
(the label comes from the authored metadata, not the staged file), and in landscape the `NEW` badge
collides with the settings chip at 1600×720. Also unaddressed: `provider=apple` on a Google device —
the entitlement provider falls back to Apple because `plugin.google.iap.billing.v2` is still commented
out in `build.settings` (`OQ-6`).
