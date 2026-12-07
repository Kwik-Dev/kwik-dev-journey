#!/usr/bin/env python3
"""Report every *.lua file the Solar2D packager will try to *compile* that is not Lua source.

Solar2D's packager compiles the whole project before it copies anything (CompileScriptsInDirectory in
corona/platform/shared/Rtt_PlatformAppPackager.cpp). It walks every directory and compiles every *.lua
file, and the only entry it skips is a name that starts with a dot. build.settings' excludeFiles is not
consulted there: it only becomes rsync --exclude flags in the copy step, which runs after the compile.

So a device build dies on the first .lua file that is not Lua — the plugin's Mustache templates, for
example — and this script finds all of them before the build does.

  Scripts/device_build.sh verify        # the same check, through that script

Exit 0 when every compiler-visible file is Lua source or Lua 5.1 bytecode, 1 otherwise.

Bytecode is reported, not failed: this Solar2D's Lua is 5.1 and loads it (the plugin ships
kwik.lua / metadata.lua and the whole kwik/ tree that way), so it compiles nothing but is harmless.
"""
import os
import sys

BYTECODE = b"\x1bLua"


def parse_failure(path):
    from luaparser import ast
    with open(path, "rb") as fh:
        src = fh.read()
    if src.startswith(BYTECODE):
        return "BYTECODE"
    try:
        ast.parse(src.decode("utf-8", "replace"))
    except Exception as exc:  # luaparser raises SyntaxException, and plain errors on odd files
        first = str(exc).strip().splitlines()[0] if str(exc).strip() else exc.__class__.__name__
        return "NOT LUA: " + first[:160]
    return None


def visible_lua(root):
    for dirpath, dirnames, filenames in os.walk(root):
        # The packager's walk skips dot-names, so this script does too.
        dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
        for name in sorted(filenames):
            if name.startswith(".") or not name.endswith(".lua"):
                continue
            yield os.path.join(dirpath, name)


def main(argv):
    try:
        import luaparser  # noqa: F401  (the checker's only dependency; checked once, up front)
    except ImportError:
        print("luaparser is missing: pip install luaparser", file=sys.stderr)
        return 2
    root = argv[1] if len(argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "Solar2D")
    root = os.path.abspath(root)
    failures, bytecode, total = [], [], 0
    for path in visible_lua(root):
        total += 1
        verdict = parse_failure(path)
        if verdict == "BYTECODE":
            bytecode.append(path)
        elif verdict:
            failures.append((path, verdict))

    rel = lambda p: os.path.relpath(p, root)
    print(f"{total} compiler-visible *.lua under {root}")
    print(f"  {len(bytecode)} of them are Lua 5.1 bytecode (the packager loads those as-is)")
    if failures:
        print(f"\n{len(failures)} file(s) that will FAIL the device build:\n")
        for path, why in failures:
            print(f"  {rel(path)}\n      {why}")
        print("\nfix: Scripts/device_build.sh prepare   (hides the plugin trees the build cannot compile)")
        return 1
    print("\nok: every compiler-visible file is Lua source or 5.1 bytecode — a device build can compile.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
