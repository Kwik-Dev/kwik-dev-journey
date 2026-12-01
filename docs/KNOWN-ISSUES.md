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
