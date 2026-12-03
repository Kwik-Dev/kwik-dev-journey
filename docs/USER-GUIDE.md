# Journey Store — user guide

The Journey Store is a small paid library shipped inside the Kwik book. A **journey** is one recorded
session: a **report** (its own HTML page) and a **recording** of that report being scrolled (an MP4).
Journeys are published in **sets** — one series per topic or season — and each journey exists in one or
more **languages**.

There are two screens, and they share one header:

* **Latest** — the newest journey you can open, shown as a page: title, one sentence, the movie and the
  report.
* **Archive** — every journey in the selected set, with what is on this device and what is not.

Everything is stored on the device and works offline once a journey is downloaded. There is no account
and no sign-in: the purchase is the platform store's (Apple in-app purchase, or a licence key in builds
that use Polar).

> These screenshots are from the iPhone X-class skin (`1125×2436`, notched). The layout is derived from
> the device's safe area, so the same components appear on any skin — only the margins change. The
> black around each screenshot is the Simulator's phone frame.

---

## 1. The header (both screens)

![the header on the latest page](img/guide/guide-latest.png)

| component | what it does |
| --- | --- |
| **Set abbreviations** (`CS`, `FX`, …) | One chip per published set, in the order you chose in settings. The **filled** chip is the set being shown. Tap another chip to switch; the archive rows and the latest page follow. The bar **scrolls horizontally** (drag) when there are more sets than fit. |
| **Selected set title** (`Cloud sandbox`) | The full name of the current set. `NEW` appears next to it when that set's newest journey has **not** been downloaded on this device yet. |
| **Globe** (`🌐 EN`) | The reading language. Tap to open the list of languages the publisher actually has, each named in its own language (`English`, `日本語`). The choice is per device and survives a relaunch. |
| **Gear** (`⚙`) | Set settings: which sets appear in the bar and in what order (see §7). |

All of it is **locked while a download is running** — one transfer at a time, so the set cannot change
underneath it. The queue row (§6) is the way out.

In landscape the header collapses to a single row — chips, title, globe, gear — because a second row
would sit on the page's headline.

![the header in landscape](img/guide/guide-latest-landscape.png)

### Landscape, in one place

Rotation is a real layout change on every store screen, not a stretched portrait view. What moves:

* **Header** — the set title joins the bar row (chips on the left, title next to them, globe and gear on
  the right). `NEW` sits immediately after the title.
* **Latest** — the movie and the report become two columns, the movie keeping 16:9, with both captions
  on one line above their slot and both `FULL` chips under their own slot. It is a page transition
  (`latest` ↔ `latest_landscape`) because a native view cannot be re-laid-out in place.
* **Archive** — the plate widens; the row grid, the pager and the footer stay the same components, just
  wider. Nothing is cropped or scrolled sideways.
* **Viewer** — the surface is re-created at the new size (a native view has no resize), inside the
  device's **safe area**: on a notched phone in landscape the black bands at the left and right are the
  notch insets, and the report simply scrolls in the narrower surface.

---

## 2. The latest page

![the latest page](img/guide/guide-latest.png)

| component | what it does |
| --- | --- |
| **Headline** | The bound journey's title, from the catalog. It is not editable in the app. |
| **Description** | One sentence about the journey, from the catalog. Journeys without one simply have no line. |
| **`VIDEO` slot** | The recording, played natively. Caption: `VIDEO · size · duration` — how big the file is and how long it runs. |
| **`▶ FULL`** (under the movie) | Opens the recording full-screen. |
| **`WEB` slot** | The journey's own report, rendered by the device's web view. Caption: `WEB · journey.html · size`. |
| **`▤ FULL`** (under the report) | Opens the report full-screen. |
| **`ARCHIVE`** (bottom left) | Goes to the archive. |
| **Source line** (bottom right) | What the page is actually showing: `DOWNLOADED · Cloud sandbox · 2026-11-28 (en)` — set, date, language — or `EMBEDDED` when nothing is downloaded and the built-in sample is shown. |

**Why the captions sit outside the slots.** A movie and a web view are native views: they draw above
everything the app itself paints, and they cannot be clipped. A caption placed "inside" a slot is not
overlapping, it is invisible, so the movie is labelled above itself and the report below itself.

**Rotation** re-flows the page into two columns — the movie keeps its 16:9 shape on the left, the report
takes the rest. It is a page transition, not a rotation of the same page, so the layout is correct in
both directions.

If the set's newest journey is not on this device, the page falls back to the newest journey in that
set that **is** complete (the archive still marks the newest one as `DOWNLOAD` / `UPDATE`).

---

## 3. The archive

![the archive](img/guide/guide-archive.png)

| component | what it does |
| --- | --- |
| **Row thumbnail** | Shop-window artwork fetched from the publisher. When it has not arrived yet, a date block (`28`) stands in — the loss case, not the normal one. |
| **Row title** | The journey's title. |
| **Row meta line** | Date · `LATEST` when it is the set's newest · duration. |
| **State badge** (right) | What the row is: `OPEN`, `DOWNLOAD`, `QUEUED`, a percentage, `UPDATE`, `RETRY`, `LOCKED`. See §4. |
| **Progress bar** | Only on a row that is downloading. |
| **Tap a row** | `OPEN` opens the journey; `DOWNLOAD`/`RETRY`/`UPDATE` starts (or refreshes) the download; `LOCKED` opens the purchase sheet; `QUEUED`/a percentage does nothing. |
| **Long-press a row** (≈ half a second) | Offers to **delete** that journey from this device. Only completes can be deleted. |
| **Pager** (`‹ 1/2 ›`) | Appears only when the set has more than four journeys. Four cards fit the plate. |
| **Footer** (`2 journeys · 34.0 MB on device`) | How many journeys the selected set has and how much space they take. It adds `· locked` while the archive is not purchased. |
| **`LATEST`** (bottom right) | Returns to the latest page. |

**Empty sets** keep the header and print `Nothing published in this set yet.` — an empty series is
still a real series, not a hidden one.

In landscape the same rows span the wider plate: thumbnail, title and badge keep their relative
positions, so the list reads identically in both orientations.

![the archive in landscape](img/guide/guide-archive-landscape.png)

---

## 4. What each badge means

| badge | meaning | what to do |
| --- | --- | --- |
| `OPEN` | Complete on this device and matching the published version. | Tap to open. |
| `DOWNLOAD` | Available, not on this device. | Tap to download. |
| `QUEUED` | Waiting behind the one transfer that is running. | Wait; the queue runs one at a time. |
| `42%` | Downloading. The percentage counts **committed bytes**, so it jumps when the movie completes. | Watch the queue row (§6) to pause or cancel. |
| `UPDATE` | On this device, but the publisher has replaced the files (a correction). | Tap to re-download. |
| `RETRY` | The last attempt failed (network, timeout, or a size/hash check). | Tap to try again. It also retries by itself inside the retry policy. |
| `LOCKED` | Not purchased. The set's newest journey is free, so there is always something to read. | Tap for the purchase sheet. |

---

## 5. The archive while it is downloading

![the archive with a transfer running](img/guide/guide-archive-downloading.png)

The **queue row** appears under the set title, and only while something is moving:

| component | what it does |
| --- | --- |
| `downloading · 1%` | The state (or `paused`) and the overall committed-bytes percentage. |
| `⏸` / `▶` | **Pause** the transfer, or **resume** it. Pausing returns the journey to a waiting state; resuming restarts the transfer (the platform's download cannot be paused in place, so a resume is a fresh attempt). |
| `✕` | **Cancel**: stops the running transfer **and empties the queue**. Everything returns to `DOWNLOAD`. |

While this row is up the set bar, the globe and the gear are locked. That is deliberate: the queue
belongs to one set/language view, and switching under it would leave the list describing something the
transfer is not.

---

## 6. Language

![the language menu](img/guide/guide-language.png)

Tap the globe for the languages the catalog actually has. A language with no journeys is not offered.
Switching:

* repaints the archive rows to that language,
* re-binds the latest page to that language's newest **translated** journey (if the newest has no
  translation, the page keeps the newest translated one and its source line names the language it
  bound),
* is remembered per device (`index.json → ui.lang`). A first launch picks the device language when the
  catalog has it, else English.

A journey that has not been translated is **not** shown under the wrong language — it simply is not in
that list. There is no cross-language substitution.

---

## 7. Set settings

![the settings sheet](img/guide/guide-settings.png)

The gear opens the sets sheet:

| component | what it does |
| --- | --- |
| `✓ CS Cloud sandbox` | Each set, with a tick when it is shown in the bar. Tapping `HIDE` removes it from the bar; `SHOW` puts it back. |
| `↑` / `↓` | Move the set up or down in the bar order. |
| `DONE` | Closes the sheet. |

Hiding a set only hides its **chip** — the rows of the set you are reading stay where they are, so the
screen never becomes a dead end. Both choices are per device and survive a relaunch.

The sheet is drawn above the page; on the latest page the movie and the report are hidden while it is
open, because otherwise they would draw over it.

---

## 8. Buying the archive

![the purchase sheet](img/guide/guide-paywall.png)

Tapping a `LOCKED` row opens the purchase sheet. The price comes from the store, so it is whatever the
App Store / Play Store (or the licence provider) reports for your region.

| component | what it does |
| --- | --- |
| `UNLOCK` | Buys the archive. One non-consumable unlocks **every** set, including sets published later. |
| `RESTORE PURCHASES` | Re-reads an existing purchase — for a new device, or after reinstalling. |
| `NOT NOW` | Closes the sheet. |

The set's newest journey is free, so the store can be read before buying anything.

---

## 9. Reading a journey

Tapping an `OPEN` row opens the viewer. It is a mode of its own: an opaque backdrop covers the page and
the strip becomes three chips.

![the viewer, report](img/guide/guide-viewer-html.png)

![the viewer, recording](img/guide/guide-viewer-video.png)

| component | what it does |
| --- | --- |
| `STORY` | The report, full-bleed. This is the journey's own HTML — it brings its own typography and scrolls like a web page. |
| `VIDEO` | The recording, letterboxed on black. It is a movie of the same report being scrolled, not a different edit. |
| `CLOSE` | Closes the viewer and returns to the archive. Leaving the page also closes it — a native view never outlives its page. |

Switching `STORY` ↔ `VIDEO` is instant: the surfaces are parked off-window rather than destroyed, so
the report keeps its scroll position and the movie keeps its playback position. Rotation inside the
viewer re-creates the surface at the new size (a native view cannot be resized) and keeps the three
chips in the strip; the black at the sides is the device's landscape safe-area inset.

![the viewer in landscape](img/guide/guide-viewer-landscape.png)

---

## 10. Offline, storage, and what is where

* **One file is the ledger**: `index.json` in the app's Application Support folder. It holds the cached
  catalog, the download records, the entitlement, and the per-device UI state (`lang`, selected set,
  shown/ordered sets).
* **Media** lives beside it: `journeys/<set>__<lang>__<date>/` for each downloaded journey, and
  `thumbs/` for the artwork. Deleting a journey deletes its folder; deleting the app deletes
  everything.
* **Offline** the archive and what is downloaded still work. The catalog is a cache; when the network
  is back the app re-syncs it and marks anything republished as `UPDATE`.
* **A transfer that is interrupted** (app killed, network lost) is not remembered as truth: on the next
  launch it becomes a waiting item and can be retried. The platform download cannot resume mid-file on
  this build, so a retry starts that file again.
* **No account.** There is nothing to sign into; the purchase lives with the platform store account and
  `RESTORE PURCHASES` is the whole recovery path for a new device.

---

## 11. If something looks wrong

| symptom | likely cause |
| --- | --- |
| The archive says `Nothing published in this set yet.` | The set exists but has no journeys in the language you are reading. Switch language, or switch set. |
| A row says `UPDATE` and will not open as new | The publisher replaced the files after you downloaded. Tap it to re-fetch. |
| A row says `RETRY` | The last attempt failed. Tap to retry; a persistent failure is usually the network or a full disk. |
| Everything is `LOCKED` | The archive is not purchased on this account/device. `RESTORE PURCHASES` first, then `UNLOCK`. |
| The latest page says `EMBEDDED` | Nothing from the selected set and language is downloaded yet. Download the `NEW` latest from the archive. |
| The bar has fewer chips than expected | Some sets are hidden in the gear's settings sheet. |
| Set or language will not change | A download is running. Pause or cancel it in the queue row first. |
