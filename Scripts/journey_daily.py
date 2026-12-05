#!/usr/bin/env python3
"""Render one HTML "daily journal" page per day of this repository's own history, and publish it.

    $ Scripts/journey_daily.py                      # dry run: what each day would say
    $ Scripts/journey_daily.py --publish            # write the dev tree (out/v1, set `journal`)
    $ Scripts/journey_daily.py --publish --set cloud --from 2026-12-01 --to 2026-12-05
    $ Scripts/journey_daily.py --publish --base-url https://journey-api-stage.kwiksher.workers.dev/v1

Why this exists: the store's real journeys are *recorded sessions* (`fixtures/sessions/`), and there
are only as many as somebody sat down and recorded. A day with work but no recording left a hole in
the archive. This fills the hole with the thing the repository actually has — the day's commits —
rather than inventing a session that never happened. What it produces is therefore **HTML only**: no
`journey.mp4`, no fake video, and the store's archive falls back to its typographic date block for
the thumbnail (R-29).

The page is self-contained by contract (`journey_publish.self_contained_faults`): inline CSS, no
remote images, no scripts. Links to the commits on GitHub are prose and stay legal.

GitButler's `GitButler Workspace Commit` merges are bookkeeping, not work, so they are skipped, and
so are merge commits with no `--numstat` of their own.
"""

from __future__ import annotations

import argparse
import datetime as dt
import html
import json
import os
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import journey_publish as jp  # noqa: E402

REPO = Path(__file__).resolve().parents[1]
SKIP_SUBJECTS = ("GitButler Workspace Commit",)

#: `git log` with a record separator that cannot appear in a subject.
LOG_FORMAT = "%x1e%H%x1f%h%x1f%ad%x1f%at%x1f%an%x1f%s%x1f%b"
STAT_FIELD = "\x1f"


def git(*args: str) -> str:
    proc = subprocess.run(["git", *args], cwd=REPO, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        raise SystemExit(f"git {' '.join(args)}: {proc.stderr.strip()}")
    return proc.stdout


def day_commits(date: str) -> list[dict]:
    """Commits authored on `date`, oldest first, with their diffstat."""
    raw = git("log", "--all", "--no-merges", f"--since={date} 00:00:00", f"--until={date} 23:59:59",
              "--date=format:%Y-%m-%d", f"--pretty=format:{LOG_FORMAT}", "--numstat")
    commits: list[dict] = []
    for chunk in raw.split("\x1e"):
        chunk = chunk.strip("\n")
        if not chunk:
            continue
        lines = chunk.split("\n")
        parts = lines[0].split(STAT_FIELD)
        if len(parts) < 6:
            continue
        sha, short, when, stamp, author, subject = parts[:6]
        body = parts[6] if len(parts) > 6 else ""
        if when != date:
            continue
        if any(subject.startswith(skip) for skip in SKIP_SUBJECTS):
            continue
        added = removed = 0
        binary = False
        files: list[str] = []
        for line in lines[1:]:
            if not line.strip():
                continue
            cols = line.split("\t")
            if len(cols) < 3:
                continue
            a, r, path = cols[0], cols[1], cols[2]
            if a.isdigit():
                added += int(a)
            else:
                binary = True
            if r.isdigit():
                removed += int(r)
            files.append(path)
        commits.append({"sha": sha, "short": short, "date": when, "stamp": int(stamp or 0),
                        "author": author, "subject": subject, "body": body.strip(),
                        "added": added, "removed": removed, "binary": binary, "files": files})
    commits.sort(key=lambda c: (c["stamp"], c["short"]))
    return commits


def commit_days(start: str | None, end: str | None) -> list[str]:
    args = ["log", "--all", "--no-merges", "--date=format:%Y-%m-%d", "--pretty=format:%ad"]
    if start:
        args.append(f"--since={start} 00:00:00")
    if end:
        args.append(f"--until={end} 23:59:59")
    days = sorted({line.strip() for line in git(*args).splitlines() if line.strip()})
    return days


def all_days(start: str, end: str) -> list[str]:
    day = dt.date.fromisoformat(start)
    last = dt.date.fromisoformat(end)
    out: list[str] = []
    while day <= last:
        out.append(day.isoformat())
        day += dt.timedelta(days=1)
    return out


def esc(text: str) -> str:
    return html.escape(text, quote=True)


def linkify(text: str) -> str:
    """`#12` becomes a link to the issue; everything else stays prose."""
    words = esc(text).split(" ")
    for i, word in enumerate(words):
        stem = word.lstrip("(").rstrip(").,;:")
        if stem.startswith("#") and stem[1:].isdigit():
            number = stem[1:]
            words[i] = word.replace(stem,
                                    f'<a href="https://github.com/Kwik-Dev/kwik-dev-journey/issues/{number}">'
                                    f"#{number}</a>")
    return " ".join(words)


def render(date: str, commits: list[dict], repo: str) -> str:
    total_added = sum(c["added"] for c in commits)
    total_removed = sum(c["removed"] for c in commits)
    files: dict[str, int] = defaultdict(int)
    for commit in commits:
        for path in commit["files"]:
            files[path] += 1

    def weekday(value: str) -> str:
        return dt.date.fromisoformat(value).strftime("%A")

    if commits:
        title = f"{date} · {len(commits)} commit{'s' if len(commits) != 1 else ''} in {repo}"
        headline = f"{len(commits)} commit{'s' if len(commits) != 1 else ''}"
        summary = f'+{total_added} −{total_removed} across {len(files)} file' \
                  f'{"s" if len(files) != 1 else ""}'
    else:
        title = f"{date} · no commits in {repo}"
        headline = "Nothing landed"
        summary = "A quiet day: no commits on any branch."

    rows = []
    for commit in commits:
        rows.append(
            '<li class="commit">'
            f'<div class="subject">{linkify(commit["subject"])}</div>'
            '<div class="meta">'
            f'<a class="sha" href="https://github.com/Kwik-Dev/{repo}/commit/{commit["sha"]}">'
            f'{esc(commit["short"])}</a>'
            f'<span class="who">{esc(commit["author"])}</span>'
            f'<span class="stat">+{commit["added"]} −{commit["removed"]}</span>'
            f'<span class="count">{len(commit["files"])} files</span>'
            "</div>"
            f'<div class="files">{esc(", ".join(commit["files"][:6]))}'
            + ("…" if len(commit["files"]) > 6 else "")
            + "</div>"
            "</li>")

    top_files = sorted(files.items(), key=lambda kv: (-kv[1], kv[0]))[:8]
    touched = "".join(
        f'<li><span class="n">{count}×</span> {esc(path)}</li>' for path, count in top_files
    ) or "<li>—</li>"

    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<style>
  :root {{ color-scheme: light; }}
  * {{ box-sizing: border-box; }}
  body {{ margin: 0; padding: 28px 22px 40px; background: #f9f6f1; color: #13161c;
         font: 15px/1.55 -apple-system, "Helvetica Neue", Arial, sans-serif; }}
  .kicker {{ font-size: 11px; letter-spacing: .14em; text-transform: uppercase; color: #7a8090; }}
  h1 {{ font-size: 30px; line-height: 1.15; margin: 6px 0 4px; letter-spacing: -.01em; }}
  h2 {{ font-size: 12px; letter-spacing: .14em; text-transform: uppercase; color: #7a8090;
        margin: 30px 0 10px; }}
  .summary {{ color: #4b5160; font-size: 14px; }}
  ul {{ list-style: none; margin: 0; padding: 0; }}
  li.commit {{ border-top: 1px solid #e4ded4; padding: 14px 0 12px; }}
  .subject {{ font-weight: 600; font-size: 15px; }}
  .subject a, .sha {{ color: #1b4fd8; text-decoration: none; }}
  .meta {{ margin-top: 4px; font-size: 11px; color: #6b7280; display: flex; gap: 12px;
           flex-wrap: wrap; }}
  .sha {{ font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }}
  .files {{ margin-top: 6px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            font-size: 11px; color: #8a7180; word-break: break-word; }}
  ol.foot {{ margin: 0; padding: 0; list-style: none; font-family: ui-monospace, Menlo, monospace;
             font-size: 11.5px; color: #4b5160; }}
  ol.foot li {{ padding: 3px 0; border-bottom: 1px dotted #e4ded4; }}
  .n {{ color: #9aa0ac; }}
  footer {{ margin-top: 34px; font-size: 10.5px; color: #9aa0ac; }}
</style>
</head>
<body>
  <div class="kicker">{esc(repo)} · {esc(weekday(date))} · {esc(date)}</div>
  <h1>{esc(headline)}</h1>
  <div class="summary">{esc(summary)}</div>

  <h2>Commits</h2>
  <ul>{''.join(rows) if rows else '<li class="commit"><div class="subject">No commits.</div></li>'}</ul>

  <h2>Files touched most</h2>
  <ol class="foot">{touched}</ol>

  <footer>Rendered from this repository's own git history — no session was recorded for this day.</footer>
</body>
</html>
"""


def publish_day(date: str, commits: list[dict], options: argparse.Namespace) -> bool:
    work = Path(options.workdir) / f"daily-{date}"
    work.mkdir(parents=True, exist_ok=True)
    page = work / "journey.html"
    page.write_text(render(date, commits, options.repo), encoding="utf-8")
    (work / "description.txt").write_text(
        f"Commits, files and issues from {date}: a journal page rendered from this repository's own "
        f"history, for a day that has no session recording.", encoding="utf-8")

    if options.dry_run:
        print(f"{date}  {len(commits)} commit(s)  {page.stat().st_size} B  (dry run)")
        return True

    argv = ["--src", str(work), "--id", date, "--date", date, "--set", options.set,
            "--abbr", options.abbr, "--set-title", options.set_title,
            "--out", str(options.out), "--language", options.language,
            "--title", f"Daily journal · {date}"]
    if options.base_url:
        argv += ["--base-url", options.base_url]
    if options.force:
        argv.append("--force")
    if options.quiet:
        argv.append("--quiet")
    status = jp.main(argv)
    print(f"{date}  {len(commits)} commit(s)  -> {'ok' if status == 0 else f'failed ({status})'}")
    return status == 0


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--from", dest="start", help="first day (default: the first commit day)")
    parser.add_argument("--to", dest="end", help="last day (default: today)")
    parser.add_argument("--set", default="journal", help="set id (default journal)")
    parser.add_argument("--abbr", default="JR", help="set abbreviation, 1-4 capitals (default JR)")
    parser.add_argument("--set-title", default="Daily journal", help="set title under the bar")
    parser.add_argument("--repo", default="kwik-dev-journey", help="repository name for links")
    parser.add_argument("--language", default="en", help="language code (default en)")
    parser.add_argument("--out", type=Path, default=Path("out/v1"), help="published tree root")
    parser.add_argument("--workdir", default="/tmp/journey-daily", help="scratch dir for the pages")
    parser.add_argument("--base-url", help="catalog baseUrl (must match the target the app uses)")
    parser.add_argument("--include-empty", action="store_true",
                        help="also render days with no commits (default: only days that have some)")
    parser.add_argument("--force", action="store_true", help="re-publish an id whose bytes changed")
    parser.add_argument("--dry-run", action="store_true", help="render into the workdir, publish nothing")
    parser.add_argument("--quiet", action="store_true")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    options = parse_args(argv)
    days = commit_days(options.start, options.end)
    if not days:
        print("no commits in that range", file=sys.stderr)
        return 1
    start = options.start or days[0]
    end = options.end or dt.date.today().isoformat()
    wanted = all_days(start, end) if options.include_empty else days

    failures = 0
    for date in wanted:
        commits = day_commits(date)
        if not publish_day(date, commits, options):
            failures += 1
    if options.dry_run:
        print(f"\ndry run: {len(wanted)} day(s) between {start} and {end}")
        return 0
    print(f"\npublished {len(wanted) - failures}/{len(wanted)} day(s) into {options.out} "
          f"(set {options.set})")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
