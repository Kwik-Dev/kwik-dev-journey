#!/usr/bin/env bash
# Hide the plugin's two non-Lua trees so a device build can compile, then put them back.
#
# Why this is needed (measured 2026-12-05, Solar2D 3.0.0 build 2026.3736):
#
#   Solar2D's packager compiles the whole project before it copies anything — see
#   CompileScriptsInDirectory() in corona/platform/shared/Rtt_PlatformAppPackager.cpp. It walks every
#   directory and compiles every *.lua file, and the ONLY thing it skips is a name that starts with a
#   dot. `excludeFiles` in build.settings is not consulted there; it is turned into rsync --exclude
#   flags by the copy script (iPhonePackageApp.lua), i.e. it decides what lands in the bundle, not
#   what gets compiled.
#
#   Two trees inside lua_modules should not be compiled. The fatal one is not Lua at all:
#
#     lua_modules/kwiksher/resources/template/   Mustache templates named *.lua    (130 files)
#     lua_modules/kwiksher/kwik.bytecode.bak/    Lua 5.1 bytecode named *.lua      (387 files)
#
#   and it stops the build on the first one it reaches:
#
#     ERROR: Could not complete build because there were compile errors in Lua file:
#       …/Solar2D/lua_modules/kwiksher/resources/template/pageX.lua
#
#   The second tree is 5.1 bytecode, which this Solar2D's Lua 5.1 does load (kwik.lua and
#   metadata.lua are bytecode too), so it is not fatal — it is 387 dead files that would be compiled
#   and, in a live build, shipped. Hiding both costs nothing.
#
#   Plugin 20261205-2026 no longer ships kwik.bytecode.bak, so on current releases only the templates
#   are there; this script still handles both, and says ABSENT for the one that is gone.
#
# Renaming them to dot-names hides them from the walk. `kwik install`/`update` restores them, which
# is fine: run this script again after an update. The `kwik` CLI reads `resources/template` at
# authoring time (kwik page/layer/command add), so restore before using those.
#
#   Scripts/device_build.sh prepare     # hide the trees *and* make the media twins, then Build
#   Scripts/device_build.sh restore     # put everything back (before authoring or committing)
#   Scripts/device_build.sh status
#   Scripts/device_build.sh verify      # compile-visibility scan: any *.lua that is not Lua
#   Scripts/device_build.sh twins       # only the media twins
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KWIK="$ROOT/Solar2D/lua_modules/kwiksher"

# source|hidden
TREES=(
  "$KWIK/resources/template|$KWIK/resources/.template"
  "$KWIK/kwik.bytecode.bak|$KWIK/.kwik.bytecode.bak"
)

# Android cannot read an .mp4 or an .html out of the APK by the file-I/O APIs — Solar2D documents the
# ban (guide: readWriteFiles -> "Android File Restrictions": .html/.htm/.3gp/.m4v/.mp4/.png/.jpg/.ttf)
# and native.newVideo / native.newWebView are file-I/O consumers, so the latest page's two *embedded*
# slots fail there with `ERROR: video file not found`. The documented workaround is to ship the same
# bytes under a name the I/O layer will open — `X.mp4.txt` — and copy them out on first use, which is
# what custom/journey/bundled_media.lua does.
#
# The twins are build artefacts, not source: gitignored here, excluded from an iOS bundle (which can
# read the originals) and swapped in for the originals in an Android bundle, where the originals are
# excluded. Without them the app is exactly as it was: the resource path, which works everywhere but
# Android.
MEDIA=(
  "Solar2D/App/journey/assets/videos/journey-cloud-sandbox.mp4"
  "Solar2D/App/journey/assets/www/journey-cloud-sandbox.html"
)

twins() {
  local made=0
  for rel in "${MEDIA[@]}"; do
    local src="$ROOT/$rel"
    if [ ! -f "$src" ]; then
      echo "missing   $rel  (nothing to twin)"
      continue
    fi
    if [ -f "$src.txt" ] && [ "$src.txt" -nt "$src" ]; then
      echo "twin ok   $rel.txt"
      continue
    fi
    cp "$src" "$src.txt"
    echo "twinned   $rel.txt  ($(wc -c < "$src" | tr -d ' ') bytes)"
    made=$((made + 1))
  done
  [ "$made" -ge 0 ]
}

untwins() {
  for rel in "${MEDIA[@]}"; do
    if [ -f "$ROOT/$rel.txt" ]; then
      rm -f "$ROOT/$rel.txt"
      echo "removed   $rel.txt"
    fi
  done
}

count_lua() {
  local dir="$1"
  [ -d "$dir" ] && find "$dir" -name '*.lua' | wc -l | tr -d ' ' || echo 0
}

prepare() {
  local moved=0
  for pair in "${TREES[@]}"; do
    local src="${pair%%|*}" dst="${pair##*|}"
    if [ -d "$src" ]; then
      mv "$src" "$dst"
      echo "hidden  ${src#$ROOT/}  ($(count_lua "$dst") *.lua files the compiler would have read)"
      moved=$((moved + 1))
    elif [ -d "$dst" ]; then
      echo "already hidden  ${dst#$ROOT/}"
    else
      echo "missing  ${src#$ROOT/}  (run: kwik install)"
    fi
  done
  echo
  twins
  echo
  echo
  echo "Now press Build in the Solar2D Simulator (Build → iOS / Build → Android)."
  echo "Afterwards:  Scripts/device_build.sh restore"
  [ "$moved" -ge 0 ] || exit 1
}

restore() {
  for pair in "${TREES[@]}"; do
    local src="${pair%%|*}" dst="${pair##*|}"
    if [ -d "$dst" ]; then
      mv "$dst" "$src"
      echo "restored  ${src#$ROOT/}"
    elif [ -d "$src" ]; then
      echo "already in place  ${src#$ROOT/}"
    else
      echo "missing  ${src#$ROOT/}  (run: kwik install)"
    fi
  done
  untwins
}

status() {
  for pair in "${TREES[@]}"; do
    local src="${pair%%|*}" dst="${pair##*|}"
    if [ -d "$dst" ]; then
      echo "HIDDEN    ${dst#$ROOT/}  ($(count_lua "$dst") *.lua)"
    elif [ -d "$src" ]; then
      echo "VISIBLE   ${src#$ROOT/}  ($(count_lua "$src") *.lua — a build will fail here)"
    else
      echo "ABSENT    ${src#$ROOT/}"
    fi
  done
}

case "${1:-}" in
  prepare) prepare ;;
  restore) restore ;;
  status)  status ;;
  twins)   twins ;;
  untwins) untwins ;;
  verify)
    # Every *.lua the packager's walk will reach, parsed. Bytecode is reported, not failed.
    exec python3 "$ROOT/Scripts/lua_syntax_check.py" "$ROOT/Solar2D"
    ;;
  *) echo "usage: $(basename "$0") {prepare|restore|status|verify|twins|untwins}" >&2; exit 2 ;;
esac
