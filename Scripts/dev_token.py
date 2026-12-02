#!/usr/bin/env python3
"""Mint and verify a development media token (HS256 JWT, the shape phase 7's Worker will verify).

    $ export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret
    $ Scripts/dev_token.py --id 2026-01-01 --ttl 31536000
    eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIyMDI2LTAxLTAxIiwi…

    $ Scripts/dev_token.py --verify <token>
    ok: 2026-01-01 scope=media
    $ Scripts/journey_dev_server.py --require-token
    [dev] http://127.0.0.1:8088/v1/catalog  (root …, token required)

Why a JWT and not a bespoke string: `R-50` says media fails closed, and the thing that has to
verify the token in phase 7 is a Worker. A token shape invented for the dev lane would be verified
by nothing; the same `sub` / `scope` / `exp` triple is what the Worker will check, so this script and
the dev server are the harness for that check instead of a rehearsal of something else.

The secret is read from `JOURNEY_DEV_TOKEN_SECRET` and never from argv: a secret with a default
value is a secret that ships. The dev lane's value is a known non-secret on purpose — the point of
`--require-token` is to prove the **server refuses without a token**, not to protect a dev tree.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import json
import os
import sys
import time

SCOPE = "media"


def _b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _unb64(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def mint(journey_id: str, secret: bytes, ttl: int, now: float | None = None) -> str:
    issued = int(now if now is not None else time.time())
    header = {"alg": "HS256", "typ": "JWT"}
    payload = {"sub": journey_id, "scope": SCOPE, "iat": issued, "exp": issued + ttl}
    body = _b64(json.dumps(header, separators=(",", ":")).encode()) + "." + \
        _b64(json.dumps(payload, separators=(",", ":")).encode())
    signature = hmac.new(secret, body.encode(), hashlib.sha256).digest()
    return body + "." + _b64(signature)


def verify(token: str, secret: bytes, now: float | None = None) -> tuple[bool, str]:
    """(ok, detail). `detail` is the subject on success, the refusal reason otherwise."""
    raw = token[2:] if token.startswith("t=") else token
    parts = raw.split(".")
    if len(parts) != 3:
        return False, "shape"
    body = parts[0] + "." + parts[1]
    expected = hmac.new(secret, body.encode(), hashlib.sha256).digest()
    try:
        if not hmac.compare_digest(expected, _unb64(parts[2])):
            return False, "signature"
        payload = json.loads(_unb64(parts[1]))
    except (ValueError, json.JSONDecodeError, TypeError):
        return False, "payload"
    if payload.get("scope") != SCOPE:
        return False, "scope"
    if int(payload.get("exp", 0)) < int(now if now is not None else time.time()):
        return False, "expired"
    subject = payload.get("sub")
    if not isinstance(subject, str) or not subject:
        return False, "subject"
    return True, subject


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--id", help="journey id this token is for (the JWT `sub`)")
    parser.add_argument("--ttl", type=int, default=31536000, help="seconds until `exp` (default 1 year: dev)")
    parser.add_argument("--verify", help="verify a token instead of minting one")
    parser.add_argument("--self-check", action="store_true",
                        help="mint one token and prove the three refusals")
    options = parser.parse_args(argv)

    secret = os.environ.get("JOURNEY_DEV_TOKEN_SECRET")
    if not secret:
        print("dev_token: set JOURNEY_DEV_TOKEN_SECRET in the environment (never on the command line)",
              file=sys.stderr)
        return 2
    key = secret.encode()

    if options.verify:
        ok, detail = verify(options.verify, key)
        print(f"{'ok' if ok else 'refused'}: {detail}" + (f" scope={SCOPE}" if ok else ""))
        return 0 if ok else 1

    if options.self_check:
        token = mint(options.id or "2026-01-01", key, options.ttl, now=1000.0)
        valid, subject = verify(token, key, now=1001.0)
        expired, why_expired = verify(token, key, now=10 ** 9)
        wrong, why_wrong = verify(token, b"other", now=1001.0)
        print(f"mint          {token}")
        print(f"valid         {valid} ({subject})")
        print(f"expired       {expired} ({why_expired})")
        print(f"wrong-secret  {wrong} ({why_wrong})")
        return 0 if valid and not expired and not wrong else 1

    if not options.id:
        parser.error("--id is required to mint a token")
    print(mint(options.id, key, options.ttl))
    return 0


if __name__ == "__main__":
    sys.exit(main())
