# App icon

Five candidates for the Journey Store app icon, generated (not hand-drawn) so they are reproducible
and easy to iterate:

```bash
python3 Scripts/make_app_icons.py     # docs/img/icon-candidate-{1..5}.png + icon-candidates.png
```

All five are **1024×1024, full-bleed, no text, no glyph that needs an explanation**. The contact sheet
also shows each at 72 px, because an icon that only reads at 1024 is not an icon.

![the five candidates](img/icon-candidates.png)

| # | name | what it says | risk |
| --- | --- | --- | --- |
| 1 | **archive stack** | a paid archive of cards, the front one a report with a play mark | the stack is the busiest mark; at 72 px the fanned edges get thin |
| 2 | **route ring** | a journey: a route with a start dot and a direction | a ring with an arrow can read as "refresh/sync" |
| 3 | **two surfaces** | what a journey *is*: a report page and a recording | the most literal, and the most distinctive at small size |
| 4 | **compass** | the journal, not the shop | compass icons are common; least specific to *this* app |
| 5 | **paper plane** | the cloud series, delivered | a plane says "send", less "archive" |

Palette matches the store's own surfaces (`JOURNEY-STORE-UI.md`): cream `#F7F3EA` and ink `#11151C`
with the indigo `#2B3A67` of the set bar, plus one warm accent (`#F0A53D`) — the same amber as `NEW`.

## Installing the chosen one (Solar2D)

Solar2D reads a book icon from files beside `build.settings`:

```bash
# macOS: .icns from a 1024 PNG (iconset needs every size; sips only downsizes, which is fine here)
mkdir -p /tmp/Journey.iconset
for s in 16 32 64 128 256 512 1024; do
  magick docs/img/icon-candidate-3.png -alpha off -resize ${s}x${s} /tmp/Journey.iconset/icon_${s}x${s}.png
done
iconutil -c icns /tmp/Journey.iconset -o Solar2D/Icon-osx.icns

# Windows
magick docs/img/icon-candidate-3.png -alpha off -define icon:auto-resize=256,128,64,48,32,16 \
  Solar2D/Icon-win32.ico
```

Apple rejects an icon with an alpha channel, so `-alpha off` is not optional. Android launcher icons
live under `Solar2D/AndroidResources/res/mipmap-*/` and want the same art at mdpi…xxxhdpi.

Nothing in the repository picks a winner: the candidates are committed, the generator is committed, and
`Icon-osx.icns` / `Icon-win32.ico` are left untouched until one is chosen.
