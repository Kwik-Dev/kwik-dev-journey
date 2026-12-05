#!/usr/bin/env python3
"""List the `require` names in this project that a built app cannot resolve.

    $ Scripts/archive_audit.py                      # the newest ~/Desktop/*.app
    $ Scripts/archive_audit.py path/to/App.app

A device build packs every compiled module into one `resource.corona-archive` under a **flattened**
name — `custom/journey/paths.lua` becomes `custom.journey.paths.lu`, `lua_modules/kwiksher/kwik.lua`
becomes `lua_modules.kwiksher.kwik.lu` — and the runtime resolves a require name as `<name>.lu` inside
that archive. So a module is only reachable if some loader maps its require name onto the packed name.
This prints the requires that nothing maps, which is the list of device-only failures to expect:

    MISS nanostores        the app's own require, mapped by a loader (Solar2D/env.lua, or the
                           vendored-library loader in custom/journey.lua)

Built-in modules (`widget`, `composer`, `lfs`, `json`, …) are not in the archive and are listed
separately — the runtime preloads them. Names the plugin rewrites into its own namespace
(`kwiksher.kwik.…`) are checked against their `lua_modules.` form, which is what the loader in
`env.lua` produces.
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILTIN = {"widget", "composer", "lfs", "json", "crypto", "socket", "sqlite3", "store", "ui",
           "storyboard", "transition", "native", "media", "plugin", "system", "graphics",
           "display", "timer", "audio", "network", "physics", "runtime"}

REQUIRE = re.compile(r"""require\s*\(?\s*["']([A-Za-z0-9_.\-]+)["']""")


def newest_app() -> Path | None:
    desktop = Path(os.path.expanduser("~/Desktop"))
    apps = sorted(desktop.glob("*.app"), key=lambda p: p.stat().st_mtime, reverse=True)
    return apps[0] if apps else None


def archive_names(app: Path) -> set[str]:
    """Entry names from `resource.corona-archive` (magic `rac`).

    Each name sits behind a little-endian 32-bit length, so the table can be walked instead of grepping
    the bytes: a bare search matches substrings of longer names and reports modules as present that the
    runtime cannot load (`nanostores.lu` inside `…vendor.nanostores.lu` is the one that fooled it).
    """
    archive = app / "resource.corona-archive"
    if not archive.exists():
        raise SystemExit(f"{app}: no resource.corona-archive — is this a device build?")
    data = archive.read_bytes()
    names: set[str] = set()
    for offset in range(len(data) - 4):
        length = int.from_bytes(data[offset:offset + 4], "little")
        if not (4 < length < 200):
            continue
        candidate = data[offset + 4:offset + 4 + length]
        if len(candidate) != length or b"\x00" in candidate:
            continue
        try:
            text = candidate.decode("ascii")
        except UnicodeDecodeError:
            continue
        if text.endswith(".lu") and "/" not in text and " " not in text:
            names.add(text)
    return names


def requires() -> set[str]:
    names: set[str] = set()
    for path in list((ROOT / "Solar2D" / "custom").rglob("*.lua")) + [ROOT / "Solar2D" / "main.lua"]:
        try:
            text = path.read_text(errors="ignore")
        except OSError:
            continue
        # commented-out requires are not requires (custom/components/index.lua keeps one)
        code = "\n".join(line.split("--")[0] for line in text.splitlines())
        names.update(REQUIRE.findall(code))
    return {n for n in names if n and not n.endswith(".")}


def resolve(name: str, packed: set[str]) -> str | None:
    candidates = [
        f"{name}.lu",                                             # the archive's own name
        # the vendored, patched copies the app actually loads (see custom/journey.lua): lua_modules
        # also has nanostores, but it is upstream and unpatched
        f"custom.journey.vendor.{name}.lu",
        f"custom.journey.vendor.nanostores.{name}.lu",
        f"lua_modules.{name}.lu",                                 # env.lua's loader
        f"lua_modules.{name.split('.')[0]}.{name.split('.')[-1]}.lu",
        # names the plugin rewrites into its own namespace land here
        f"lua_modules.kwiksher.kwik.{name}.lu",
    ]
    for candidate in candidates:
        if candidate in packed:
            return candidate
    return None


def main(argv: list[str]) -> int:
    app = Path(argv[1]).expanduser() if len(argv) > 1 else newest_app()
    if app is None:
        raise SystemExit("no .app found; pass a path")
    packed = archive_names(app)
    wanted = requires()
    print(f"{app.name}: {len(packed)} packed modules, {len(wanted)} distinct requires\n")
    missing = []
    for name in sorted(wanted):
        if name in BUILTIN:
            continue
        hit = resolve(name, packed)
        if hit is None:
            missing.append(name)
            print(f"  MISS  {name}")
        else:
            print(f"  ok    {name:52} -> {hit}")
    print(f"\n{len(missing)} unresolved: {', '.join(missing) if missing else 'none'}")
    return 1 if missing else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
