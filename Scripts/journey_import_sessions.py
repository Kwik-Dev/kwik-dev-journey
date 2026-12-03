#!/usr/bin/env python3
"""Import recorded journey sessions (an HTML report + its MP4) as publishable journey folders.

    $ Scripts/journey_import_sessions.py                      # dry run: what would be imported
    $ Scripts/journey_import_sessions.py --import             # write fixtures/sessions/<date>/
    $ Scripts/journey_import_sessions.py --import --publish    # …and package them into out/v1
    $ Scripts/journey_import_sessions.py --import --publish --check

A "journey session" is one recorded run: a self-contained HTML report and the presentation MP4 made
from the same run, which is what `JOURNEY-STORE-DESIGN.md` §4.1 calls a journey's two halves. The
pairs shipped to date live in `~/GitHub/kwik5-siteground/docs/` as
`journey-<name>.html` / `journey-<name>.mp4`.

Each pair becomes `fixtures/sessions/<YYYY-MM-DD>/journey.html` + `journey.mp4`:

* the id is the **MP4's mtime date** — the session's recording date, not the day it was imported, so
  re-running the import does not invent a new journey;
* two sessions recorded on the same day get `-b`, `-c` … so ids stay unique and sortable;
* `thumb.jpg` is not produced here: `journey_publish.py` extracts it from the MP4 (T-1.5).

`fixtures/sessions/` is gitignored on purpose — these are 33 MB real recordings, and the committed
fixtures stay tiny so the test suite runs anywhere. `out/v1` is gitignored for the same reason; the
result is checked locally against `Scripts/journey_dev_server.py` before anything goes to the bucket.

Local check, after `--import --publish`:

    $ export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret
    $ Scripts/journey_dev_server.py --require-token          # http://127.0.0.1:8088/v1
    $ curl -s localhost:8088/v1/catalog | head -c 300        # public
    $ curl -si localhost:8088/v1/journeys/<id>/journey.mp4   # 403 without a token (R-50)
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HTML_NAME = "journey.html"
MP4_NAME = "journey.mp4"
DEFAULT_SOURCE = Path.home() / "GitHub" / "kwik5-siteground" / "docs"
DEFAULT_INTO = REPO / "fixtures" / "sessions"


def find_pairs(source: Path) -> list[tuple[Path, Path]]:
    """HTML/MP4 pairs that share a stem, in the order the source directory lists them."""
    pairs = []
    for mp4 in sorted(source.glob("*.mp4")):
        html = mp4.with_suffix(".html")
        if html.exists():
            pairs.append((html, mp4))
    return pairs


def session_date(mp4: Path) -> dt.date:
    return dt.date.fromtimestamp(mp4.stat().st_mtime)


def plan(pairs: list[tuple[Path, Path]]) -> list[dict]:
    """Assign one id per pair, de-duplicating same-day sessions with -b, -c …"""
    used: dict[str, int] = {}
    rows = []
    for html, mp4 in pairs:
        day = session_date(mp4).isoformat()
        count = used.get(day, 0) + 1
        used[day] = count
        jid = day if count == 1 else f"{day}-{chr(ord('a') + count - 1)}"
        rows.append({
            "id": jid, "date": day, "html": html, "mp4": mp4,
            "mp4_bytes": mp4.stat().st_size, "html_bytes": html.stat().st_size,
        })
    rows.sort(key=lambda row: row["id"])
    return rows


def duration(mp4: Path) -> str:
    try:
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-select_streams", "v:0",
             "-show_entries", "format=duration", "-of", "csv=p=0", str(mp4)],
            capture_output=True, text=True, check=True).stdout.strip()
        return f"{float(out):.0f}s"
    except (subprocess.CalledProcessError, ValueError, FileNotFoundError):
        return "?"


def human(n: int) -> str:
    return f"{n / (1024 * 1024):.1f} MB"


def descriptions(source: Path) -> dict[str, str]:
    """Authored copy for the latest page, keyed by the session's file stem.

    It lives in the repository (fixtures/session-descriptions.json) rather than only in the imported
    folder, because the imported folder is gitignored — a re-import must not lose the words.
    """
    import json as _json
    sidecar = REPO / "fixtures" / "session-descriptions.json"
    if not sidecar.exists():
        return {}
    raw = _json.loads(sidecar.read_text())
    return {key: value for key, value in raw.items() if not key.startswith("_")}


def import_one(row: dict, into: Path, copy: str = "") -> Path:
    target = into / row["id"]
    target.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(row["html"], target / HTML_NAME)
    shutil.copyfile(row["mp4"], target / MP4_NAME)
    if copy:
        (target / "description.txt").write_text(copy.strip() + "\n", encoding="utf-8")
    return target


def repair_catalog(root: Path, set_id: str) -> None:
    """A `--latest` pin that was written before its journey exists makes every later publish fail
    the tree check. Reset such a pin to the newest id that is actually there; say so, do not hide it.
    """
    path = root / "catalog.json"
    if not path.exists():
        return
    catalog = json.loads(path.read_text())
    for journey_set in catalog.get("sets", []):
        if journey_set.get("id") != set_id:
            continue
        rows = journey_set.get("journeys", [])
        ids = sorted(entry["id"] for entry in rows)
        if not ids:
            continue
        if journey_set.get("latest") not in ids:
            print(f"repair: set {set_id} latest {journey_set.get('latest')!r} is not in the tree; "
                  f"resetting to {ids[-1]!r}", file=sys.stderr)
            journey_set["latest"] = ids[-1]
        # the publisher enforces "only the latest is free" (US-1) on every write, so a hand-repaired
        # `latest` has to carry that with it or the next check fails
        for entry in rows:
            entry["free"] = entry["id"] == journey_set["latest"]
    path.write_text(json.dumps(catalog, indent=2, sort_keys=True) + "\n")


def publish(folder: Path, latest: str | None, root: Path, quiet: bool,
            set_id: str, abbr: str, set_title: str, language: str) -> int:
    command = [sys.executable, str(REPO / "Scripts" / "journey_publish.py"),
               "--src", str(folder), "--out", str(root), "--force",
               "--set", set_id, "--abbr", abbr, "--set-title", set_title,
               "--language", language]
    if latest:
        command += ["--latest", latest]
    if quiet:
        command.append("--quiet")
    print("  $ " + " ".join(command[1:]))
    return subprocess.run(command, cwd=REPO).returncode


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Import recorded journey sessions as publishable journey folders.")
    parser.add_argument("--from", dest="source", type=Path, default=DEFAULT_SOURCE,
                        help=f"directory holding journey-<name>.html/.mp4 pairs (default {DEFAULT_SOURCE})")
    parser.add_argument("--into", type=Path, default=DEFAULT_INTO,
                        help=f"where the journey folders are written (default {DEFAULT_INTO.name}/)")
    parser.add_argument("--out", type=Path, default=REPO / "out" / "v1",
                        help="publish tree root (default out/v1)")
    parser.add_argument("--latest", help="pin catalog latest (default: the newest imported id)")
    parser.add_argument("--set", default="cloud", help="set id (default: cloud)")
    parser.add_argument("--abbr", default="CS", help="authored set abbreviation (default: CS)")
    parser.add_argument("--set-title", default="Cloud sandbox", help="the set's full title")
    parser.add_argument("--import", dest="do_import", action="store_true", help="copy the pairs")
    parser.add_argument("--publish", dest="do_publish", action="store_true",
                        help="run journey_publish.py for every imported folder")
    parser.add_argument("--check", action="store_true", help="run journey_publish.py --check at the end")
    parser.add_argument("--quiet", action="store_true")
    options = parser.parse_args(argv)

    if not options.source.is_dir():
        print(f"no such source directory: {options.source}", file=sys.stderr)
        return 2

    pairs = find_pairs(options.source)
    if not pairs:
        print(f"no <name>.html/.mp4 pairs in {options.source}", file=sys.stderr)
        return 2

    rows = plan(pairs)
    latest = options.latest or rows[-1]["id"]

    print(f"sessions in {options.source}: {len(rows)}")
    for row in rows:
        print(f"  {row['id']}  {human(row['html_bytes']):>8} html  {human(row['mp4_bytes']):>8} mp4"
              f"  {duration(row['mp4']):>5}  {row['html'].name}")

    if not options.do_import and not options.do_publish:
        print(f"\ndry run. --import writes {options.into}/<date>/journey.{'html,mp4'}"
              f"\n         --publish packages them into {options.out} (latest {latest})")
        return 0

    copy = descriptions(options.source)
    if options.do_import:
        for row in rows:
            text = copy.get(row["mp4"].stem, "")
            if not text:
                print(f"warning: no description for {row['mp4'].stem}", file=sys.stderr)
            folder = import_one(row, options.into, text)
            print(f"imported {folder.relative_to(REPO)}")
    else:
        print("--publish needs the folders on disk: add --import", file=sys.stderr)
        return 2

    if options.do_publish:
        repair_catalog(options.out, options.set)
        # Date order matters: each publish makes the newest date the catalog's `latest`, and the
        # publisher enforces US-1 on every write — only the latest is free. So the last folder
        # published ends up free and every earlier one ends up paid, which is the archive the
        # paywall exists for. No `--free` flag is needed and none would help.
        for row in rows:
            print(f"publishing {row['id']}")
            code = publish(options.into / row["id"], None, options.out, options.quiet,
                           options.set, options.abbr, options.set_title, "en")
            if code != 0:
                print(f"publish failed for {row['id']} (exit {code})", file=sys.stderr)
                return code

        if options.latest and options.latest != rows[-1]["id"]:
            print(f"pinning latest {options.latest}")
            code = publish(options.into / options.latest, options.latest, options.out,
                           options.quiet, options.set, options.abbr, options.set_title, "en")
            if code != 0:
                return code

    if options.check:
        return subprocess.run(
            [sys.executable, str(REPO / "Scripts" / "journey_publish.py"),
             "--check", "--out", str(options.out)], cwd=REPO).returncode

    print(f"\nnext: export JOURNEY_DEV_TOKEN_SECRET=…  and run Scripts/journey_dev_server.py --require-token")
    return 0


if __name__ == "__main__":
    sys.exit(main())
