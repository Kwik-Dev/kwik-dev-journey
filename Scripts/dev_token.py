#!/usr/bin/env python3
"""Mint a dev media token, so the client's token path can be exercised without a Worker.

    $ Scripts/dev_token.py --id 2026-01-01 --ttl 900
    t=2026-01-01.1750000000.9f2c…

The dev env sets `mediaToken = false` because `Scripts/journey_dev_server.py` checks nothing (R-50:
a token nobody validates is worse than no token). This script exists for the other direction — a
client build that *does* attach `?t=` and a server that refuses it — and for the Worker's own
development harness, where the same `id.sig` shape is what phase 7 verifies.

The secret is read from the environment (`JOURNEY_DEV_TOKEN_SECRET`), never from argv, and the
script refuses to run without one: a "secret" with a default value is a secret that ships.
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import os
import sys
import time


def mint(journey_id: str, secret: bytes, ttl: int, now: float | None = None) -> str:
    issued = int(now if now is not None else time.time())
    expires = issued + ttl
    payload = f"{journey_id}.{expires}"
    signature = hmac.new(secret, payload.encode(), hashlib.sha256).hexdigest()[:32]
    return f"t={journey_id}.{expires}.{signature}"


def verify(token: str, secret: bytes, now: float | None = None) -> tuple[bool, str]:
    """Mirror of what the Worker does: split, recompute, compare, then check the clock."""
    raw = token[2:] if token.startswith("t=") else token
    parts = raw.split(".")
    if len(parts) != 3:
        return False, "shape"
    journey_id, expires_raw, signature = parts
    if not expires_raw.isdigit():
        return False, "expiry"
    payload = f"{journey_id}.{expires_raw}"
    expected = hmac.new(secret, payload.encode(), hashlib.sha256).hexdigest()[:32]
    if not hmac.compare_digest(expected, signature):
        return False, "signature"
    if int(expires_raw) < int(now if now is not None else time.time()):
        return False, "expired"
    return True, journey_id


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--id", help="journey id (YYYY-MM-DD) — required to mint")
    parser.add_argument("--ttl", type=int, default=900, help="seconds the token stays valid")
    parser.add_argument("--verify", help="verify a token instead of minting one")
    parser.add_argument("--self-check", action="store_true", help="round-trip a token and exit")
    options = parser.parse_args(argv)

    secret = os.environ.get("JOURNEY_DEV_TOKEN_SECRET")
    if not secret:
        print("dev_token: set JOURNEY_DEV_TOKEN_SECRET in the environment (never on the command line)",
              file=sys.stderr)
        return 2
    key = secret.encode()

    if options.verify:
        ok, detail = verify(options.verify, key)
        print(f"{'ok' if ok else 'refused'}: {detail}")
        return 0 if ok else 1

    if not options.id and not options.self_check:
        parser.error("--id is required to mint a token")

    if options.self_check:
        token = mint(options.id, key, options.ttl, now=1000.0)
        ok, detail = verify(token, key, now=1001.0)
        expired, why = verify(token, key, now=10 ** 6)
        wrong, how = verify(token, b"other", now=1001.0)
        print(f"mint  {token}")
        print(f"valid {ok} ({detail})")
        print(f"expired {expired} ({why})")
        print(f"wrong-secret {wrong} ({how})")
        return 0 if ok and not expired and not wrong else 1

    print(mint(options.id, key, options.ttl))
    return 0


if __name__ == "__main__":
    sys.exit(main())
