// journey-api — the four routes the client actually calls.
//
// `custom/journey/remote.lua` asks for exactly three shapes, and `Server/journey-api/README.md`
// states the rule for each:
//
//   GET  /v1/catalog                    public, ETag + 304 on If-None-Match
//   GET  /v1/thumbs/...                public, cacheable (R-54)
//   GET  /v1/journeys/...              ?t= token required, else 403 — FAIL CLOSED (R-50),
//                                      HEAD and Range supported
//
// Everything under journeys/ is paid media, so the token check runs BEFORE the bucket lookup: a
// deployment with no SIGNING_SECRET returns 403 rather than an open bucket. ALLOW_OPEN_MEDIA exists
// for the local harness only (`.dev.vars`, gitignored) and is never set on stage or production.
//
// The token is the HS256 JWT `Scripts/dev_token.py` mints and phase 7 verifies: sub = journey id,
// scope = media, exp = seconds. Comparing `sub` to the id in the path is what stops a token for one
// journey from fetching another.

export interface Env {
  BUCKET: R2Bucket;
  SIGNING_SECRET?: string;
  ALLOW_OPEN_MEDIA?: string;
}

const MEDIA_PREFIX = "/v1/journeys/";
const THUMBS_PREFIX = "/v1/thumbs/";
const MEDIA_FILES = new Set(["meta.json", "journey.html", "journey.mp4"]);

const TYPES: Record<string, string> = {
  html: "text/html; charset=utf-8",
  mp4: "video/mp4",
  json: "application/json",
  jpg: "image/jpeg",
};

function contentType(key: string): string {
  const ext = key.slice(key.lastIndexOf(".") + 1).toLowerCase();
  return TYPES[ext] ?? "application/octet-stream";
}

function b64urlToBytes(value: string): Uint8Array {
  const b64 = value.replace(/-/g, "+").replace(/_/g, "/");
  const padded = b64 + "=".repeat((4 - (b64.length % 4)) % 4);
  const raw = atob(padded);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return bytes;
}

/** Verify an HS256 media token and that it was minted for this journey id. */
async function mediaTokenOk(token: string, journeyId: string, secret: string): Promise<boolean> {
  const parts = token.split(".");
  if (parts.length !== 3) return false;
  const [header, payload, signature] = parts;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const ok = await crypto.subtle.verify(
    "HMAC",
    key,
    b64urlToBytes(signature),
    new TextEncoder().encode(`${header}.${payload}`),
  );
  if (!ok) return false;

  let claims: { sub?: unknown; scope?: unknown; exp?: unknown };
  try {
    claims = JSON.parse(new TextDecoder().decode(b64urlToBytes(payload)));
  } catch {
    return false;
  }
  if (claims.scope !== "media") return false;
  if (typeof claims.exp === "number" && claims.exp * 1000 < Date.now()) return false;
  return claims.sub === journeyId;
}

/** `bytes=N-` or `bytes=N-M`; anything else is ignored (and answered with the whole object). */
function parseRange(header: string | null): { offset: number; length?: number } | null {
  const m = /^bytes=(\d+)-(\d*)$/.exec((header ?? "").trim());
  if (!m) return null;
  const offset = Number(m[1]);
  if (!m[2]) return { offset };
  const end = Number(m[2]);
  if (end < offset) return null;
  return { offset, length: end - offset + 1 };
}

async function serveObject(
  env: Env,
  key: string,
  request: Request,
  cacheControl: string,
): Promise<Response> {
  const range = parseRange(request.headers.get("range"));
  const object = await env.BUCKET.get(key, range ? { range } : undefined);
  if (object === null) return new Response("not found", { status: 404 });

  const headers = new Headers({
    "accept-ranges": "bytes",
    "cache-control": cacheControl,
    "content-type": contentType(key),
  });

  // `range` is only meaningful when we asked for one: Miniflare reports `{offset: 0, length: size}`
  // on a plain get, and answering that as 206 would mislabel every full object.
  const got = range ? (object.range as { offset?: number; length?: number } | undefined) : undefined;
  if (got && typeof got.offset === "number") {
    const offset = got.offset;
    const length = got.length ?? object.size - offset;
    headers.set("content-range", `bytes ${offset}-${offset + length - 1}/${object.size}`);
    headers.set("content-length", String(length));
    return new Response(request.method === "HEAD" ? null : object.body, { status: 206, headers });
  }

  headers.set("content-length", String(object.size));
  headers.set("etag", object.httpEtag);
  return new Response(request.method === "HEAD" ? null : object.body, { status: 200, headers });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("method not allowed", { status: 405, headers: { allow: "GET, HEAD" } });
    }
    if (path.includes("..")) return new Response("bad request", { status: 400 });

    // ---- paid media: token first, bucket second
    if (path.startsWith(MEDIA_PREFIX)) {
      const parts = path.split("/"); // ["", "v1", "journeys", <set>, <lang>, <id>, <file>]
      const id = parts[5] ?? "";
      const file = parts[6] ?? "";
      if (!id || !MEDIA_FILES.has(file)) return new Response("not found", { status: 404 });

      if (env.ALLOW_OPEN_MEDIA !== "true") {
        const token = url.searchParams.get("t");
        const secret = env.SIGNING_SECRET;
        if (!token || !secret || !(await mediaTokenOk(token, id, secret))) {
          return new Response("forbidden", { status: 403 });
        }
      }
      return serveObject(env, path.slice("/v1/".length), request, "private, no-store");
    }

    if (path === "/v1/catalog") {
      const head = await env.BUCKET.head("catalog.json");
      if (head === null) return new Response("not found", { status: 404 });
      const etag = head.httpEtag;
      const headers = {
        etag,
        "cache-control": "no-cache",
        "content-type": TYPES.json,
        "access-control-expose-headers": "ETag",
      };
      if (request.headers.get("if-none-match") === etag) {
        return new Response(null, { status: 304, headers });
      }
      const object = await env.BUCKET.get("catalog.json");
      if (object === null) return new Response("not found", { status: 404 });
      return new Response(request.method === "HEAD" ? null : object.body, { status: 200, headers });
    }

    if (path.startsWith(THUMBS_PREFIX)) {
      return serveObject(env, path.slice("/v1/".length), request, "public, max-age=86400");
    }

    return new Response("not found", { status: 404 });
  },
} satisfies ExportedHandler<Env>;
