# journey-api — the Cloudflare side of the Journey Store

The Worker the app talks to: one bucket binding, four routes, no secrets in code. This file is both
the contract (what the publisher must satisfy, what the client asks for) and the runbook for the
thing that now exists.

## Status

| item | state |
| --- | --- |
| `GET /v1/catalog` — public, `ETag` + `304` | **deployed** (`T-7.2`) |
| `GET /v1/thumbs/…` — public, cacheable | **deployed** (`T-7.2`) |
| `GET\|HEAD /v1/journeys/…` — `?t=` else `403`, `Range` → `206` | **deployed** (`T-7.2`) |
| `POST /v1/entitlement/polar` — mints the media token | **not built** (`T-7.6`) |
| `POST /v1/entitlement/apple` | **not built** (`T-8.1`) |
| rate limits + logs | logs on, limits not built (`T-7.4`) |
| CORS | not needed yet: the journey HTML is loaded from `Application Support` (`A-5` is the web viewer) |

Live hosts (no custom domain — `kwiksher.com` is not a Cloudflare zone, `AD-16` / `OQ-9`):

```
stage       https://journey-api-stage.kwiksher.workers.dev    bucket journey-media-stage
production  https://journey-api.kwiksher.workers.dev          bucket journey-media   (not deployed yet)
```

`wrangler deploy` prints the host and the version id; that output is the authority.

## What the publisher writes

`Scripts/journey_publish.py --src <dir>` builds a tree that *is* the bucket layout:

```
catalog.json                     ← the one replaced object (no-cache)
journeys/<set>/<lang>/<id>/meta.json       ← immutable media, never overwritten (A-3)
journeys/<set>/<lang>/<id>/journey.html
journeys/<set>/<lang>/<id>/journey.mp4
thumbs/<set>/<lang>/<id>.jpg    ← shop window, OUTSIDE journeys/ (R-54), public
```

`journeys/` is the paid tree and is token-gated. `thumbs/` and `catalog.json` are public: a locked
card still shows artwork without leaking a journey.

## The routes and what each one promises

| route | promise |
| --- | --- |
| `GET /v1/catalog` | public; `ETag` from the object; `304` when `If-None-Match` matches; `cache-control: no-cache` |
| `GET /v1/thumbs/<set>/<lang>/<id>.jpg` | public, `cache-control: public, max-age=86400` |
| `GET\|HEAD /v1/journeys/<set>/<lang>/<id>/<file>` | `?t=` JWT required — **fails closed** (`R-50`); only `meta.json`, `journey.html`, `journey.mp4`; `Range` → `206` + `content-range`; `HEAD` with no body; `cache-control: private, no-store` |
| anything else | `404`; anything but `GET`/`HEAD` → `405` |

The token is the HS256 JWT `Scripts/dev_token.py` mints: `sub` = journey id, `scope` = `media`,
`exp` = seconds. The Worker compares `sub` to the id in the path, so a token for one journey cannot
fetch another — and because the check happens **before** the bucket lookup, a deployment with no
`SIGNING_SECRET` answers `403` rather than serving an open bucket.

## Run it locally

```bash
cd Server/journey-api
npm install
npm test                      # 13 tests against a real Miniflare R2 binding
npm run typecheck

cp .dev.vars.example .dev.vars   # ALLOW_OPEN_MEDIA=true, local harness only
npm run dev                      # http://127.0.0.1:8787/v1
```

Seed the local bucket from a tree you already published (note `--local`):

```bash
npx wrangler r2 object put journey-media/catalog.json --file ../../out/v1/catalog.json --local
npx wrangler r2 object put "journey-media/journeys/cloud/en/2026-11-28/journey.mp4" \
    --file ../../out/v1/journeys/cloud/en/2026-11-28/journey.mp4 --local
```

With no `.dev.vars`, the Worker behaves exactly like stage: media needs a token. The dev env
(`custom/config/env/dev.lua`) already carries one minted from `JOURNEY_DEV_TOKEN_SECRET`, so
`Scripts/journey_dev_server.py --require-token` and `wrangler dev` agree about what a valid request
looks like.

## Deploy

```bash
wrangler secret put SIGNING_SECRET --env stage    # you, not CI; keep it out of transcripts
wrangler deploy --env stage
wrangler deploy                                   # production (default env → journey-media)
```

`SIGNING_SECRET` is the only secret the implemented routes need. It is also the key every media URL
depends on: rotating it invalidates tokens already handed out (they expire, so the window is the
token TTL).

Upload the tree afterwards — the publisher enforces `--check` before sending anything:

```bash
export JOURNEY_RCLONE_REMOTE=r2 JOURNEY_R2_BUCKET=journey-media-stage
Scripts/journey_publish.py --check && Scripts/journey_publish.py --upload
```

`rclone` needs an S3-compatible remote pointed at the R2 endpoint. Without it, `wrangler r2 object
put <bucket>/<key> --file <path> --remote` does the same thing one object at a time (`--remote` is
required; the default is local storage).

## Verify a deployment

```bash
H=https://journey-api-stage.kwiksher.workers.dev
curl -sI $H/v1/catalog | grep -i '^etag'                                     # ETag present
curl -s -o /dev/null -w '%{http_code}\n' $H/v1/thumbs/…/<id>.jpg             # 200
curl -s -o /dev/null -w '%{http_code}\n' $H/v1/journeys/…/<id>/journey.mp4   # 403
curl -s -o /dev/null -w '%{http_code}\n' -H 'Range: bytes=0-9' \
     "$H/v1/journeys/…/<id>/journey.mp4?t=<token>"                          # 206
```

Measured on `journey-api-stage`, 2026-12-05, with the `fixtures/en/2026-01-01` journey in the
bucket: catalog `200` + `etag` + `304` on the conditional, thumb `200 image/jpeg`, media `403`
without a token (and `403` for a token minted for another id, an expired one, a forged signature,
or the wrong scope — `npm test` asserts all of those).

## What is left

`T-7.4` rate limits, `T-7.6` the Polar entitlement endpoint (which is where a media token should be
minted instead of shipping a long-lived one), `T-8.1` the Apple one, and the bucket-level settings
that are not in code: both buckets private, no `r2.dev` subdomain, no public bucket URL.
