#!/usr/bin/env python3
"""The dev stand-in for the Worker: same paths, same headers, no Cloudflare account.

    $ Scripts/journey_dev_server.py                 # serves out/v1 on http://127.0.0.1:8088/v1
    $ Scripts/journey_dev_server.py --port 8088 --root out/v1

`python3 -m http.server` is not enough: the client asks for `/v1/catalog` (no extension), sends
`If-None-Match` and expects a 304, and resumes a killed `mp4` with `Range: bytes=N-` + `If-Range`
expecting a 206 (design §11.2, T-3.7). Those are the three behaviours this adds.

Token checks: off by default, on with `--require-token`. When on, every request under
`/v1/journeys/` needs a `?t=` JWT minted by `Scripts/dev_token.py` and answered with **403**
otherwise — the dev lane's rehearsal of R-50 (`catalog.json` and `thumbs/` stay public, design
§11.4). The dev env sends a token (`mediaToken = true`), so a client that stops sending one fails
here rather than silently in production.
"""

from __future__ import annotations

import argparse
import email.utils
import hashlib
import json
import os
import re
import sys
import time
from urllib.parse import parse_qs, urlparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

RANGE_RE = re.compile(r"^bytes=(?P<start>\d*)-(?P<end>\d*)$")
CONTENT_TYPES = {
    ".json": "application/json",
    ".html": "text/html; charset=utf-8",
    ".mp4": "video/mp4",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
}

ROOT = Path("out/v1")
REQUIRE_TOKEN = False   # --require-token: media under journeys/ needs a valid `?t=` (R-50)
RATE = 0  # bytes/second; 0 = as fast as the socket takes it (a --rate makes resume testable)


def token_ok(query: dict) -> tuple[bool, str]:
    """Verify a `?t=` JWT with Scripts/dev_token.py — the same check phase 7's Worker performs."""
    if not REQUIRE_TOKEN:
        return True, "open"
    raw = (query.get("t") or [""])[0]
    if not raw:
        return False, "missing"
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import dev_token  # noqa: PLC0415 (only needed when the flag is on)
    secret = os.environ.get("JOURNEY_DEV_TOKEN_SECRET")
    if not secret:
        return False, "server has no JOURNEY_DEV_TOKEN_SECRET"
    return dev_token.verify(raw, secret.encode())


def etag_for(path: Path) -> str:
    """Strong ETag over the bytes: the client compares it with `--checksum`-stable values."""
    digest = hashlib.sha256(path.read_bytes()).hexdigest()[:32]
    return f'"{digest}"'


class Handler(BaseHTTPRequestHandler):
    server_version = "journey-dev/1"

    def do_HEAD(self):  # noqa: N802 (http.server naming)
        self.respond(body=False)

    def do_GET(self):  # noqa: N802
        self.respond(body=True)

    # ------------------------------------------------------------------ routing

    def target(self) -> Path | None:
        parsed = urlparse(self.path)
        path = parsed.path
        if path in ("/v1/catalog", "/v1/catalog.json"):
            path = "/v1/catalog.json"
        if not path.startswith("/v1/"):
            return None
        relative = path[len("/v1/"):]
        if not relative or ".." in Path(relative).parts:
            return None
        candidate = (ROOT / relative).resolve()
        try:
            candidate.relative_to(ROOT.resolve())
        except ValueError:
            return None
        if relative.startswith("journeys/"):
            ok, detail = token_ok(parse_qs(parsed.query))
            if not ok:
                self.fail(403, f"media token refused: {detail}")
                return None
        return candidate

    # ------------------------------------------------------------------ response

    def respond(self, body: bool) -> None:
        target = self.target()
        if target is None:
            return self.fail(404, "not found")
        if target.is_dir():
            return self.fail(404, "not found")
        if not target.exists():
            return self.fail(404, f"no such object: {self.path}")

        size = target.stat().st_size
        etag = etag_for(target) if size < (64 << 20) else f'"{size}-{int(target.stat().st_mtime)}"'
        mime = CONTENT_TYPES.get(target.suffix.lower(), "application/octet-stream")
        last_modified = email.utils.formatdate(target.stat().st_mtime, usegmt=True)

        if self.headers.get("If-None-Match") == etag:
            self.send_response(304)
            self.send_header("ETag", etag)
            self.send_header("Last-Modified", last_modified)
            self.end_headers()
            return

        start, end, partial = 0, size - 1, False
        header = self.headers.get("Range")
        if header:
            match = RANGE_RE.match(header.strip())
            if match:
                if_range = self.headers.get("If-Range")
                if if_range and if_range not in (etag, last_modified):
                    pass  # the object changed: a 200 with the whole body is the correct answer
                else:
                    start = int(match["start"] or 0)
                    end = int(match["end"]) if match["end"] else size - 1
                    if start >= size or end < start:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{size}")
                        self.end_headers()
                        return
                    end = min(end, size - 1)
                    partial = True

        length = end - start + 1
        self.send_response(206 if partial else 200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(length))
        self.send_header("ETag", etag)
        self.send_header("Last-Modified", last_modified)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Cache-Control", "no-cache")
        if partial:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()

        if not body:
            return
        with target.open("rb") as handle:
            handle.seek(start)
            remaining = length
            while remaining:
                chunk = handle.read(min(1 << 16, remaining))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)
                if RATE > 0:
                    time.sleep(len(chunk) / RATE)

    def fail(self, code: int, message: str) -> None:
        payload = json.dumps({"error": message, "status": code}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(payload)

    def log_message(self, fmt: str, *args) -> None:  # keep the access log one line per request
        sys.stderr.write("[dev] %s %s\n" % (self.address_string(), fmt % args))


def main(argv: list[str] | None = None) -> int:
    global ROOT
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=Path("out/v1"), help="tree to serve (default out/v1)")
    parser.add_argument("--port", type=int, default=8088)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--require-token", action="store_true",
                        help="403 any /v1/journeys/ request without a valid ?t= JWT (R-50)")
    parser.add_argument("--rate", type=int, default=0,
                        help="bytes per second (0 = unthrottled); a slow mp4 is how resume is tested")
    options = parser.parse_args(argv)

    global RATE, REQUIRE_TOKEN
    RATE = max(0, options.rate)
    REQUIRE_TOKEN = options.require_token
    ROOT = options.root.resolve()
    if not (ROOT / "catalog.json").exists():
        print(f"warning: {ROOT}/catalog.json does not exist — run Scripts/journey_publish.py --src … first",
              file=sys.stderr)
    server = ThreadingHTTPServer((options.host, options.port), Handler)
    print(f"[dev] http://{options.host}:{options.port}/v1/catalog  (root {ROOT}, "
          f"token {'required' if REQUIRE_TOKEN else 'not checked'})", file=sys.stderr)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
