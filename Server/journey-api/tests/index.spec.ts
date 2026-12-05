import { env, SELF } from "cloudflare:test";
import { beforeAll, describe, expect, it } from "vitest";
import type { Env } from "../src/index";

declare module "cloudflare:test" {
  interface ProvidedEnv extends Env {}
}

// The contract these assert is `Server/journey-api/README.md`'s route table, i.e. what
// `custom/journey/remote.lua` asks for and what T-7.2 has to prove: 200 / 304 / 206 / 403 / HEAD.

const SECRET = "test-only-secret-not-a-real-key";
const ID = "2026-11-28";
const BASE = "https://journey-api.test";

const MP4 = new Uint8Array(64).map((_, i) => i); // 64 bytes: enough for a real Range answer

/** Mint the same HS256 token `Scripts/dev_token.py` mints. */
async function token(claims: Record<string, unknown>): Promise<string> {
  const enc = new TextEncoder();
  const b64url = (bytes: Uint8Array) =>
    btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

  const header = b64url(enc.encode(JSON.stringify({ alg: "HS256", typ: "JWT" })));
  const payload = b64url(enc.encode(JSON.stringify(claims)));
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(SECRET),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(`${header}.${payload}`));
  return `${header}.${payload}.${b64url(new Uint8Array(sig))}`;
}

const soon = () => Math.floor(Date.now() / 1000) + 3600;

beforeAll(async () => {
  await env.BUCKET.put("catalog.json", JSON.stringify({ schemaVersion: 2, sets: [] }), {
    httpMetadata: { contentType: "application/json" },
  });
  await env.BUCKET.put(`journeys/cloud/en/${ID}/journey.mp4`, MP4, {
    httpMetadata: { contentType: "video/mp4" },
  });
  await env.BUCKET.put(`journeys/cloud/en/${ID}/journey.html`, "<!doctype html><p>hi</p>");
  await env.BUCKET.put(`thumbs/cloud/en/${ID}.jpg`, new Uint8Array([0xff, 0xd8, 0xff]));
});

describe("catalog", () => {
  it("is public and carries an ETag", async () => {
    const res = await SELF.fetch(`${BASE}/v1/catalog`);
    expect(res.status).toBe(200);
    expect(res.headers.get("etag")).toBeTruthy();
    expect(await res.json()).toMatchObject({ schemaVersion: 2 });
  });

  it("answers 304 to the ETag it issued", async () => {
    const first = await SELF.fetch(`${BASE}/v1/catalog`);
    const etag = first.headers.get("etag")!;
    const again = await SELF.fetch(`${BASE}/v1/catalog`, { headers: { "if-none-match": etag } });
    expect(again.status).toBe(304);
    expect(again.body).toBeNull();
  });
});

describe("thumbs", () => {
  it("is public and cacheable", async () => {
    const res = await SELF.fetch(`${BASE}/v1/thumbs/cloud/en/${ID}.jpg`);
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toBe("image/jpeg");
    expect(res.headers.get("cache-control")).toContain("public");
  });
});

describe("media fails closed", () => {
  const media = `${BASE}/v1/journeys/cloud/en/${ID}/journey.mp4`;

  it("refuses without a token", async () => {
    expect((await SELF.fetch(media)).status).toBe(403);
  });

  it("refuses a forged signature", async () => {
    const forged = `${await token({ sub: ID, scope: "media", exp: soon() })}x`;
    expect((await SELF.fetch(`${media}?t=${forged}`)).status).toBe(403);
  });

  it("refuses an expired token", async () => {
    const expired = await token({ sub: ID, scope: "media", exp: 1 });
    expect((await SELF.fetch(`${media}?t=${expired}`)).status).toBe(403);
  });

  it("refuses a token minted for another journey", async () => {
    const other = await token({ sub: "2026-01-01", scope: "media", exp: soon() });
    expect((await SELF.fetch(`${media}?t=${other}`)).status).toBe(403);
  });

  it("refuses a token that is not a media token", async () => {
    const wrongScope = await token({ sub: ID, scope: "entitlement", exp: soon() });
    expect((await SELF.fetch(`${media}?t=${wrongScope}`)).status).toBe(403);
  });

  it("serves with a valid token, and only for the files a journey has", async () => {
    const ok = await token({ sub: ID, scope: "media", exp: soon() });
    expect((await SELF.fetch(`${media}?t=${ok}`)).status).toBe(200);
    expect((await SELF.fetch(`${BASE}/v1/journeys/cloud/en/${ID}/secrets.txt?t=${ok}`)).status).toBe(404);
  });
});

describe("range and HEAD", () => {
  const media = `${BASE}/v1/journeys/cloud/en/${ID}/journey.mp4`;

  it("answers a resumed transfer with 206 and the asked-for bytes", async () => {
    const ok = await token({ sub: ID, scope: "media", exp: soon() });
    const res = await SELF.fetch(`${media}?t=${ok}`, { headers: { range: "bytes=32-" } });
    expect(res.status).toBe(206);
    expect(res.headers.get("content-range")).toBe("bytes 32-63/64");
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(MP4.slice(32));
  });

  it("answers HEAD without a body", async () => {
    const ok = await token({ sub: ID, scope: "media", exp: soon() });
    const res = await SELF.fetch(`${media}?t=${ok}`, { method: "HEAD" });
    expect(res.status).toBe(200);
    expect(res.headers.get("content-length")).toBe("64");
    expect(await res.text()).toBe("");
  });

  it("still requires the token for HEAD", async () => {
    const res = await SELF.fetch(media, { method: "HEAD" });
    expect(res.status).toBe(403);
  });
});

describe("unknown routes", () => {
  it("404s, and rejects anything but GET/HEAD", async () => {
    expect((await SELF.fetch(`${BASE}/v1/nope`)).status).toBe(404);
    expect((await SELF.fetch(`${BASE}/v1/catalog`, { method: "POST" })).status).toBe(405);
  });
});
