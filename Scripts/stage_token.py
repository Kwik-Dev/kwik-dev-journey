#!/usr/bin/env python3
"""Mint a stage media token and write it into `custom/config/env/stage.lua` (T-7.6's stopgap).

    $ Scripts/stage_token.py --id 2026-01-01 --secret-from .env.stage
    stage_tokens.lua: 2026-01-01 -> eyJhbGciOiJIUzI1NiIs…

    $ Scripts/stage_token.py --check --secret-from .env.stage
    ok   2026-01-01  exp 2027-12-05  (312 days left)

Why a token in a shipped file at all: the app has exactly one way to attach `?t=` today — a static
token in the environment table (`cfg.tokenFor(id)`), and the stage Worker needs one to serve media
at all. It is public by construction (it ships inside the app), so `config.lua` refuses
`devTokens` on `prod`; stage carries them until `POST /v1/entitlement/...` mints tokens from a
receipt.

The secret is read from `JOURNEY_DEV_TOKEN_SECRET`, or from a dotenv-style file given with
`--secret-from` (the variable `SIGNING_SECRET`, falling back to `JOURNEY_DEV_TOKEN_SECRET`). It is
never an argv value and never printed: the whole point of a signing key is that it stays on the
server.

One token per journey id, because the Worker compares the token's `sub` to the id in the path: a
single token cannot unlock a set, only the journey it names.
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import dev_token  # noqa: E402  same HS256 shape the Worker verifies

ENV_DIR = Path(__file__).resolve().parents[1] / "Solar2D" / "custom" / "config" / "env"

#: The tokens are per-deployment credentials, so they live in a gitignored module beside `stage.lua`
#: and never in the tracked env table. This file is created on the machine that mints them.
TOKENS = ENV_DIR / "stage_tokens.lua"

HEADER = """-- Stage media tokens — LOCAL, GITIGNORED, never committed.
--
-- Tickets signed with the stage Worker's SIGNING_SECRET (not the key itself). One journey each, one
-- year, and per deployment — so they are machine state, not source. Minted by
-- `Scripts/stage_token.py --id <journey-id> --secret-from .env.stage`.
return {
"""

BLOCK = re.compile(r"return\s*\{(?P<body>[^}]*)\}", re.S)
ENTRY = re.compile(r'\[\s*"(?P<id>[^"]+)"\s*\]\s*=\s*"(?P<token>[^"]*)"')


def read_secret(path: str | None) -> bytes | None:
    if path:
        try:
            for line in Path(path).read_text().splitlines():
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, _, value = line.partition("=")
                if key.strip().lstrip("export ").strip() in ("SIGNING_SECRET", "JOURNEY_DEV_TOKEN_SECRET"):
                    return value.strip().strip('"').strip("'").encode()
        except OSError as err:
            print(f"cannot read {path}: {err}", file=sys.stderr)
            return None
        print(f"{path}: no SIGNING_SECRET / JOURNEY_DEV_TOKEN_SECRET", file=sys.stderr)
        return None
    value = os.environ.get("JOURNEY_DEV_TOKEN_SECRET") or os.environ.get("SIGNING_SECRET")
    return value.encode() if value else None


def entries(body: str) -> dict[str, str]:
    return {m.group("id"): m.group("token") for m in ENTRY.finditer(body)}


def write_entries(path: Path, tokens: dict[str, str]) -> None:
    # The first mint creates the file: main() builds the same HEADER in memory, so write_entries has to
    # accept that it may not exist yet rather than reading it back unconditionally.
    text = path.read_text() if path.exists() else HEADER + "}\n"
    match = BLOCK.search(text)
    if not match:
        raise SystemExit(f"{path}: no `devTokens = {{ … }}` block to fill")
    if tokens:
        lines = "".join(f'\n    ["{jid}"] = "{tok}",' for jid, tok in sorted(tokens.items()))
        body = lines + "\n  "
    else:
        body = ""
    path.write_text(text[: match.start("body")] + body + text[match.end("body"):])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--id", action="append", default=[], metavar="JOURNEY_ID",
                        help="journey id to mint for (repeatable); omit with --check to verify all")
    parser.add_argument("--ttl", type=int, default=365 * 24 * 3600,
                        help="lifetime in seconds (default one year)")
    parser.add_argument("--secret-from", metavar="FILE",
                        help="dotenv file to read SIGNING_SECRET from (e.g. .env.stage)")
    parser.add_argument("--tokens", type=Path, default=TOKENS,
                        help="the gitignored token module to write (default: custom/config/env/stage_tokens.lua)")
    parser.add_argument("--check", action="store_true",
                        help="verify every token already in the file; write nothing")
    parser.add_argument("--remove", metavar="JOURNEY_ID", action="append", default=[],
                        help="drop a journey's token")
    args = parser.parse_args(argv)

    # --remove needs no key: dropping a line out of an env table is not a signing operation.
    secret = None
    if not (args.remove and not args.id and not args.check):
        secret = read_secret(args.secret_from)
        if not secret:
            print("set JOURNEY_DEV_TOKEN_SECRET or pass --secret-from .env.stage", file=sys.stderr)
            return 2

    text = args.tokens.read_text() if args.tokens.exists() else HEADER + "}\n"
    match = BLOCK.search(text)
    if not match:
        print(f"{args.tokens}: not a `return {{ … }}` module", file=sys.stderr)
        return 2
    tokens = entries(match.group("body"))

    if args.check:
        if not tokens:
            print(f"{args.tokens.name}: no tokens (mint one with --id <journey-id>)")
            return 0
        bad = 0
        for jid, token in sorted(tokens.items()):
            ok, detail = dev_token.verify(token, secret)
            if not ok:
                print(f"FAIL {jid}: {detail}")
                bad += 1
                continue
            if detail != jid:
                print(f"FAIL {jid}: token is for {detail}")
                bad += 1
                continue
            payload = dev_token._unb64(token.split(".")[1])  # noqa: SLF001 — local introspection
            import json

            exp = int(json.loads(payload).get("exp", 0))
            days = (exp - int(dt.datetime.now().timestamp())) // 86400
            when = dt.datetime.fromtimestamp(exp).strftime("%Y-%m-%d")
            print(f"ok   {jid}  exp {when}  ({days} days left)")
        return 1 if bad else 0

    for jid in args.remove:
        tokens.pop(jid, None)
    for jid in args.id:
        tokens[jid] = dev_token.mint(jid, secret, args.ttl)
        print(f"{args.tokens.name}: {jid} -> {tokens[jid][:28]}…")

    if args.id or args.remove:
        write_entries(args.tokens, tokens)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
