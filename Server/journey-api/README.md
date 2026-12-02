# journey-api — the Cloudflare side (phase 7)

Nothing here is built yet: this file is the contract the **publisher** has to satisfy today and the
**Worker** has to satisfy in phase 7, so the upload path can be exercised without inventing a bucket
layout twice.

## What the publisher writes

`Scripts/journey_publish.py --src <dir>` builds a tree that is *already* the bucket layout:

```
out/v1/catalog.json                     ← the one replaced object
out/v1/journeys/<id>/meta.json          ← immutable media, never overwritten (A-3)
out/v1/journeys/<id>/journey.html
out/v1/journeys/<id>/journey.mp4
out/v1/thumbs/<id>.jpg                  ← shop window, OUTSIDE journeys/ (R-54), public
```

`journeys/` is the paid tree and is token-gated. `thumbs/` and `catalog.json` are public: a locked
card still shows artwork without leaking a journey.

## Uploading

```bash
export JOURNEY_RCLONE_REMOTE=r2            # an rclone remote with the R2 key already in its config
export JOURNEY_R2_BUCKET=journey-media     # or journey-media-stage
Scripts/journey_publish.py --upload --dry-run   # prints the three commands
Scripts/journey_publish.py --upload
```

The three commands are deliberate:

| command | why |
| --- | --- |
| `rclone copy --immutable journeys/ …` | media never overwrites a path; a correction is a new id (`A-3`) |
| `rclone copy --immutable thumbs/ …` | same, and a thumb is cheap to re-publish under a new id |
| `rclone copyto catalog.json …` | the catalog is the one object that must be replaced, with `Cache-Control: no-cache` |

`--upload` refuses to run if `--check` fails, and reads credentials **only** from the environment
(`N-13`): no key is ever an argument, printed, or written into `out/`, `catalog.json` or the script.
`rclone.conf`, `.dev.vars` and `out/` are gitignored.

## What phase 7's Worker has to do with it

| route | check |
| --- | --- |
| `GET /v1/catalog` | public; `ETag` + `304` on `If-None-Match` |
| `GET /v1/journeys/<id>/<file>` | token **fails closed** (`R-50`): no `?t=`, bad signature or expired → `403`; `HEAD` and `Range` supported |
| `GET /v1/thumbs/<id>.jpg` | public, cacheable |
| `/v1/entitlement/<provider>` | mints the media token (`sub` = journey id, `scope` = `media`, `exp`) |

The dev lane already proves the shape of that check: `Scripts/dev_token.py` mints the same HS256 JWT
and `Scripts/journey_dev_server.py --require-token` refuses media without it —

```
$ curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8088/v1/journeys/2026-01-01/journey.html
403
$ curl -s -o /dev/null -w '%{http_code}\n' "…/journey.html?t=$TOKEN"
200
```

so a client that stops sending `?t=` fails loudly here rather than silently in production.

## Not in this file

The bucket's creation, the custom domain (`journeys.kwiksher.com`, `AD-16`), the CORS policy and the
Worker's own deploy are phase 7 (`JOURNEY-STORE-PLAN.md` T-7.1–T-7.6); the credentials each needs are
tabulated in `JOURNEY-STORE-DESIGN.md` §12.1.
