# kwik-dev-journey — Journey Store

Solar2D + [Kwik 5](https://github.com/Kwik-Dev/kwik5-document) のアプリです。**最新のジャーニー**
（自己完結した HTML レポートと、同じ内容を録画した MP4）と、**有料アーカイブ**（過去のジャーニー）、
そして端末内のファイルを全画面で再生する**ビューア**が用意されています。

クラウドにアーカイブされているジャーニーのメディアはダウンロード可能です。アプリは小さな `catalog.json` を取得し、選ばれたジャーニーの
`journey.html` / `journey.mp4` を `Application Support` にダウンロードして、サイズ（可能なら sha256）を
検証します。実体は **Cloudflare R2（Worker 経由）** にあり、有料メディアとして表示されています。
メディアトークンを購入することでファイルはダウンロード可能となります。

- 1 つのカタログに複数の**セット**（Cloud sandbox / Fixtures …）と言語（en / ja）。
- 購入判定: ストアビルドは `iap_badger`、直接ダウンロード版は Polar のライセンスキー。
- このリポジトリはクライアントです。配信側は `Scripts/` と `Server/` にあります。

> **現状。** クライアント・パブリッシャー・開発サーバーは端から端まで動作し、Cloudflare の Worker も
> 実装済みで **stage にデプロイ**されています（`journey-api-stage.kwiksher.workers.dev`、バケットは
> `journey-media-stage`）。ルートは catalog・thumbs・トークン付きメディアの 3 つです。
> その Worker でまだ作っていないもの（主な要件順）:
>
> * **entitlement エンドポイント** — `POST /v1/entitlement/{polar,apple}` がライセンスキーや StoreKit
>   の JWS から短命のメディアトークンを発行する（`T-7.6`, `T-8.1`）。現在のトークンは手作業で発行し、
>   有効期限は 1 年です;
> * **レート制限** — リクエストを数えておらず `429` もありません（`T-7.4`）;
> * **CORS** — `OPTIONS` も `Allow-Origin` も無く、ブラウザには `405` が返ります。Web ビューアはまだ
>   この API を使えません（`DESIGN` §20）;
> * **`If-Range` の検証** — バリデータを確認せず `206` を返します（`journeys/` が不変の間は無害）;
> * **トークンの失効と期限** — `SIGNING_SECRET` のローテーションが唯一の手段で、そのとき全トークンが
>   一度に無効になります;
> * **サーバー側の台帳・構造化エラー・デプロイパイプライン** — ダウンロード状態は端末の
>   `index.json` にしか無く、エラーはリクエスト ID の無い平文、デプロイは手作業の `wrangler deploy`
>   で CI もカスタムドメインも無く（ゾーンが無い、`OQ-9`）、本番は未デプロイです;
> * **バケット設定** — 非公開バケットと `r2.dev` 無効はダッシュボード頼みで、何も検証していません
>   （`R-50`）。
>
> 未実装一覧は
> [`Server/journey-api/README.md`](Server/journey-api/README.md#not-implemented-yet) にあります。
> リリース計画の前に [`docs/JOURNEY-STORE-HANDOFF.md`](docs/JOURNEY-STORE-HANDOFF.md) を読んでください。

---

## なぜ Web アプリではなくアプリなのか

このリポジトリは**ショップのデモ**で、完成したアイテム課金のストア実装ではありません。売り物は無く、購入の
経路——StoreKit は `iap_badger`、デスクトップ版は Polar——はつながってはいますが実証されていません。動いているのは
それ以外の部分です。ジャーニーを選び、Cloudflare の staging バケットからダウンロードし、ネットワーク
を切った状態で端末上で開く。デモの狙いはそこにあります。買ったジャーニーはストリームしたものと違う
振る舞いをし、その違いがジャーニー・ストーリーのビジネスの形になります。YouTube はちょうど逆で、
あちらはストリーミングが製品でダウンロードボタンは便利機能ですが、こちらはダウンロードこそが対価の
対象になります。

だからクライアントはアプリです。その取引が起き、ファイルが残るのはストアであり、Web ビューアは同じ
API を共有します（`docs/JOURNEY-STORE-DESIGN.md` §20）。

---

## 目次

| パス | 内容 |
| --- | --- |
| `Solar2D/` | アプリ本体。`main.lua` がブック（常に `journey`）と**ターゲット**を決めます |
| `Solar2D/App/journey/` | Kwik ブック: `latest` / `latest_landscape` / `archive`（exporter の出力） |
| `Solar2D/custom/journey/` | ストア本体: カタログ、ダウンローダー、購入判定、ヘッダー、アーカイブ、ビューア、env テーブル |
| `Solar2D/custom/config/env/` | `{dev,stage,prod}.lua` — ターゲット別の公開識別子。**秘密情報は入れません** |
| `Scripts/` | `journey_publish.py`（パッケージ＋アップロード）、`journey_dev_server.py`、`dev_token.py`、`journey_import_sessions.py` |
| `Server/journey-api/` | Worker の契約: バケット構成、ルート、トークン規則 |
| `fixtures/` | 開発レーンとテストが使う小さなジャーニー |
| `tests/` | ヘッドレス Lua テスト（`lua tests/run.lua`） |
| `docs/` | 設計・要件・計画・UI リファレンス・既知の問題 |

---

## 1. 必要なもの

| ツール | 用途 |
| --- | --- |
| macOS | Simulator と `kwik` CLI は現在 macOS のみ対応 |
| **Solar2D / Corona Simulator** | アプリの実行。`kwik doctor` が検出します |
| **`kwik` CLI**（[kwik5-CLI](https://github.com/Kwik-Dev/kwik5-CLI)） | Kwik モジュールの導入、プロジェクトマニフェストの作成、Simulator の起動 |
| Python 3 | パブリッシャー、開発サーバー、テスト |
| `rclone`（任意） | 手元から R2 へアップロードする場合のみ |
| `wrangler` と Cloudflare アカウント（任意） | stage / 本番のみ |

```bash
curl -fsSL https://raw.githubusercontent.com/Kwik-Dev/kwik5-CLI/main/install.sh | sh
kwik doctor            # 環境・プロジェクト・リリースチャンネルを確認
```

## 2. 動く状態のチェックアウトを作る

`.kwik/`（プロジェクトマニフェスト、gitignore 対象）と `Solar2D/lua_modules/`（Kwik プラグイン、
gitignore 対象）は**リポジトリに含まれません**。そのためクローンしただけでは起動できません。
`kwik new --force` は既存ディレクトリにマージし、ファイルを上書きせず、コミットも作りません。

```bash
git clone https://github.com/Kwik-Dev/kwik-dev-journey.git
cd ..
kwik new kwik-dev-journey --force     # .kwik/project.json 作成、lua_modules とスキンを導入
cd kwik-dev-journey

kwik run .                            # Simulator 起動。ログ: .kwik/logs/simulator.log
kwik run . --follow                   # 同上、ログに追従
kwik screenshot shot.png              # Simulator 画面の PNG
```

`kwik run` は `Solar2D/main.lua` を使います。ブックとターゲットはそこで決まります。

```lua
env.book   = "journey"
env.page   = "latest"
env.mode   = "production"      -- デバイススキン実行: エディタ用の装飾なし
env.target = "dev"            -- dev | stage | prod   ← ビルドで変えるのはこの 1 行
```

`env.target` が `custom/config/env/<target>.lua`（API ベース、配信ホスト、Polar のモード、プロダクト
ID、ログレベル）を選びます。`custom/journey/config.lua` は不整合なら起動を拒否します。名前を変え忘れた
`stage.lua`、dev 以外での平文 `http://`、本番での `mockEntitled` は起動しません。

起動時には領域の寸法と、次のような 1 行が出ます。「どの環境で、ゲートが効いているか」が分かります。

```
[journey] boot safe=375x734 at 0,44 · actual=375x812 at -0,-0 · plate=359x684 at 8,52
[journey] boot schema=1 entries=2 entitled=false catalog=pending journeys=5 target=dev provider=apple mediaToken=true
```

**スクリーンショットとネイティブビュー。** `kwik screenshot` は `native.newWebView` /
`native.newVideo` を写せません（シーングラフの外にあるため）。ビューアを撮ると背景とチップは写りますが
動画は写りません。ネイティブビューを含む画面は macOS の `screencapture -x` で撮り、Simulator の
ウィンドウに切り抜いてください。

---

## 3. ローカルで試す（Cloudflare アカウント不要）

開発レーンは 3 つの部品からなり、それぞれのレイアウトは本番と 1 対 1 に対応しています。だから同じ
クライアントコードがフォルダ・`wrangler dev`・R2 のどれに対しても動きます。

```
ジャーニーフォルダ (html, mp4, thumb)
        │  Scripts/journey_publish.py
        ▼
out/v1/                    ← バケットとバイト単位で同じ構成
        │  Scripts/journey_dev_server.py     （または wrangler dev --local）
        ▼
http://127.0.0.1:8088/v1   ← ターゲット "dev" の apiBase
        ▲
        │  アプリ（env.target = "dev"）
```

### 3.1 ツリーを作る

```bash
# リポジトリ同梱のフィクスチャ
Scripts/journey_publish.py --src fixtures/journeys/2026-01-01 --set fixtures --abbr FX

# 実際の録画から（既定: ~/GitHub/kwik5-siteground/docs/journey-*.{html,mp4}）
Scripts/journey_import_sessions.py                       # ドライラン: 何を取り込むか
Scripts/journey_import_sessions.py --import --publish    # コピー＋パッケージ＋カタログ
```

パブリッシャーが守る 2 つの規則:

* **`journeys/` は不変。** バイトが変わった `id` の再パブリッシュは拒否されます。修正は新しい id です。
  `--force` は開発ループ専用です。
* **最新のジャーニーが無料**で、カタログの `latest` になります。日付順に取り込んでください。最後に
  取り込んだものが無料、それ以前は有料アーカイブに入ります。

### 3.2 配信する

```bash
Scripts/journey_dev_server.py                  # http://127.0.0.1:8088/v1/catalog
Scripts/journey_dev_server.py --require-token  # トークン無しのメディアは 403（R-50 のリハーサル）
```

`python3 -m http.server` では**足りません**。クライアントは拡張子なしの `/v1/catalog` を要求し、
`If-None-Match` を送って `304` を期待し、中断したダウンロードを `Range` / `If-Range` で再開して
`206` を期待します。開発サーバーはこの 3 つを実装しています。

`--require-token` を使う場合、Worker と同じ形のトークンを発行します。

```bash
export JOURNEY_DEV_TOKEN_SECRET=dev-only-not-a-secret
Scripts/dev_token.py --id 2026-01-01 --ttl 31536000     # HS256, sub=id, scope=media
```

`custom/config/env/dev.lua` には長期間有効な開発用トークンが入っているため、開発レーンは既定で
トークン経路を通ります。`?t=` を送らなくなったクライアントは、本番ではなくここで失敗します。

### 3.3 アプリを起動する

```bash
kwik run .
```

`latest` から始まり、ヘッダーバーでセットを切り替え、`ARCHIVE` をタップ、行をタップしてジャーニーを
開き、`STORY` / `VIDEO` で表示面を切り替え、`CLOSE` で戻ります。購入判定が下りるまでアーカイブは
ロックされます。ローカルでアーカイブを確認したいときは `dev.lua` の `mockEntitled = true` を使います
（出荷ビルドでは絶対に使わないこと。本番はこの値では起動を拒否します）。

### 3.4 スクリプトによるゲート（スクリーンショットの作り方）

`Solar2D/main.lua` には、タップ無しでページやビューアを操作するスイッチがコメントアウトされて
います。Simulator は Corona オブジェクトへの合成タップを届けないため、ゲートはコンポーネントの
API を直接呼びます（`docs/JOURNEY-STORE-UI.md` §4.2b、`docs/KNOWN-ISSUES.md` §27）。

```lua
-- env.journeyAutoNav = "archive"
-- env.journeyAutoArchive = "viewer"        -- ビューアを開き、次に VIDEO へ
-- env.journeyAutoViewerId = "cloud__en__2026-11-28"
-- env.journeyCapture = "archive.png"
```

通常の実行ではコメントアウトしたままにしてください。有効にすると毎回の起動がゲート実行になります。

---

## 4. テスト

```bash
lua tests/run.lua                                  # 98 アサーション: paths, catalog, fsm, providers, viewer
python3 Scripts/tests/test_journey_publish.py       # 35 テスト: パブリッシャーの契約
Scripts/journey_publish.py --check                  # 出荷前にツリー全体を検証
kwik doctor                                         # 環境・プロジェクト・リリースチャンネル
```

Lua のスイートは実モジュールを、偽のファイルシステムと偽の Corona（display オブジェクト、
`enterFrame` レジストリ、時計をテストが持つ video）に対して実行します。スクリーンショットでは
分からないもの（リスナー数、ドラッグ中に抑制される処理、`close` 後に残らないこと）はそこで検証して
います。Simulator 側の証拠は `docs/evidence/` にあります。

Worker 自身のテスト（vitest + miniflare、`T-7.2`）はまだありません。

---

## 5. コンテンツをパブリッシュする

パブリッシャーはバケット構成をそのまま書き出すので、ローカルでも本番でも同じ操作になります。

```
out/v1/catalog.json                          ← 置き換えてよい唯一のオブジェクト
out/v1/journeys/<set>/<lang>/<id>/meta.json  ← 不変のメディア
out/v1/journeys/<set>/<lang>/<id>/journey.html
out/v1/journeys/<set>/<lang>/<id>/journey.mp4
out/v1/thumbs/<set>/<lang>/<id>.jpg         ← journeys/ の外にある公開サムネイル
```

```bash
Scripts/journey_publish.py --check                       # ツリー内の全ジャーニーを検証
Scripts/journey_publish.py --src out/2026-12-01 --date 2026-12-01 \
    --set cloud --abbr CS --set-title "Cloud sandbox" \
    --base-url https://journey-api.kwiksher.workers.dev/v1   # ← アプリが叩くホスト
```

**`--base-url` はターゲットごとに変わります。** dev のベース URL で本番ツリーを出すと、全端末が
`127.0.0.1` を見に行きます。`--check` が検証するのはロールとサイズであって、ホストの正しさでは
ありません。

アップロードは `rclone` で、認証情報は環境変数のみです（引数にも、リポジトリ内のファイルにも
書きません）。

```bash
export JOURNEY_RCLONE_REMOTE=r2          # R2 の鍵を持つ rclone リモート
export JOURNEY_R2_BUCKET=journey-media   # または journey-media-stage

Scripts/journey_publish.py --upload --dry-run    # 実行する 3 コマンドを表示
Scripts/journey_publish.py --upload              # --check が失敗すると実行しない
```

3 つのコマンドは意図的です。`journeys/` と `thumbs/` は `--immutable` で上がり（パスは上書き
されません）、`catalog.json` だけが `Cache-Control: no-cache` 付きの `copyto` です。

> `docs/JOURNEY-STORE-ENVIRONMENTS.md` §5 はまだ `R2_ACCOUNT_ID` / `R2_ACCESS_KEY_ID` /
> `R2_SECRET_ACCESS_KEY` と `--env` フラグを説明しています。実際のスクリプトは
> `JOURNEY_RCLONE_REMOTE` + `JOURNEY_R2_BUCKET` を読み、`--env` はありません。ドキュメントが
> 修正されるまではスクリプトを信じてください。

---

## 6. stage / 本番のための Cloudflare 設定

3 つのターゲット、1 つのコード経路です。権威は `docs/JOURNEY-STORE-ENVIRONMENTS.md` で、ここは
運用向けの要約です。

```
端末 ── https ──► journey-api.kwiksher.workers.dev   (stage: journey-api-stage.…)
                        │  workers.dev を使用: kwiksher.com は Cloudflare のゾーンではない（AD-16 / OQ-9）
                        ▼
                   Worker journey-api  ── R2 バインディング ──►  bucket journey-media（非公開）
                        │                                     bucket journey-media-stage
                        │  /v1/catalog        公開, ETag + 304
                        │  /v1/thumbs/…      公開, キャッシュ可
                        │  /v1/journeys/…    ?t= 必須、無ければ 403。HEAD と Range 対応
                        └  /v1/entitlement/…  メディアトークンを発行（未実装）
```

バケットに**公開 URL はありません**。`r2.dev` も公開バケット用ドメインも使いません。Worker は
バインディング経由でアクセスするので漏れる鍵がなく、メディアの規則はフェイルクローズです。

### 6.1 ダッシュボードで作るもの

| 項目 | stage | 本番 |
| --- | --- | --- |
| R2 バケット | `journey-media-stage` | `journey-media` |
| 公開アクセス | **無効**（`r2.dev` を切る、バケットにカスタムドメインを付けない） | **無効** |
| Worker | `journey-api-stage`（`wrangler deploy --env stage`） | `journey-api`（既定 env） |
| ホスト | `https://journey-api-stage.kwiksher.workers.dev` | `https://journey-api.kwiksher.workers.dev` |
| アプリの API ベース | `https://journey-api-stage.kwiksher.workers.dev/v1` | `https://journey-api.kwiksher.workers.dev/v1` |
| カスタムドメイン | **不可** — `kwiksher.com` は Cloudflare のゾーンではない | 同左 |

このアカウントにはゾーンが無いため、`journeys.kwiksher.com` を Worker のカスタムドメインには
できません（`OQ-9`、2026-12-05 に計測）。両ターゲットとも `*.workers.dev` で配信します。無料で TLS も
付き、DNS も不要ですが、`apiBase` はバイナリに同梱されるため「リリースなしでバックエンドを付け替える」
という `AD-16` の利点は失われます。`journeys.kwiksher.com` だけを独自ゾーンとして Cloudflare に
移すのが upgrade path で、公開前に行う方がはるかに安く済みます。

### 6.2 Worker（Phase 7 で実装予定）

`Server/journey-api/{wrangler.toml,src/index.ts,tests/}` として実装済みで、stage にはデプロイ済みです
（Miniflare の実際の R2 バインディングに対するテスト 13 件）。Worker にあるのは catalog・thumbs・
トークン付きメディアの 3 ルートだけで、entitlement エンドポイント、レート制限、CORS、デプロイ
パイプラインは未実装です。何が何を止めているかは
[`Server/journey-api/README.md`](Server/journey-api/README.md#not-implemented-yet) に一覧があります。
環境の分離は dotenv ファイルではなく wrangler の environment で行います。

```toml
# Server/journey-api/wrangler.toml
name = "journey-api"

[[r2_buckets]]
binding = "BUCKET"
bucket_name = "journey-media"

[env.stage]
[[env.stage.r2_buckets]]
binding = "BUCKET"
bucket_name = "journey-media-stage"
```

`routes` ブロックはありません。`custom_domain` にはゾーンが必要で、それが無いためです。

| 変数 | 種別 | dev | stage | 本番 |
| --- | --- | --- | --- | --- |
| `ALLOW_OPEN_MEDIA` | var | `"true"`（ローカル計測のみ） | なし | なし |
| `SIGNING_SECRET` | secret | 任意 | 必須 | 必須 |
| `POLAR_ACCESS_TOKEN` | secret | 任意 | sandbox | live |
| `POLAR_WEBHOOK_SECRET` | secret | 任意 | sandbox | live |
| `POLAR_ORGANIZATION_ID` | var | プレースホルダー | sandbox org | live org |
| `APPLE_KEY_ID` / `ISSUER_ID` / `PRIVATE_KEY` | secret | – | sandbox | live |
| `PLAY_SERVICE_ACCOUNT_JSON` | secret | – | – | Android 出荷時 |

```bash
cd Server/journey-api
npm install && npm test                             # ルートのテスト 13 件。アカウント不要
wrangler secret put SIGNING_SECRET --env stage      # wrangler.toml にもアプリにも書かない
wrangler deploy --env stage                         # workers.dev のホストと version id を表示
wrangler dev --local --port 8787                    # .dev.vars（gitignore）を読む
```

`ALLOW_OPEN_MEDIA=true` はトークン検査を切る唯一のフラグです。ローカルの `.dev.vars` にだけ置き、
それ以外には置きません。ローカルでトークン経路を通す場合:

```bash
cd Server/journey-api
printf 'ALLOW_OPEN_MEDIA=true\n' > .dev.vars
npx wrangler dev --local --port 8787
# その後: apiBase = "http://127.0.0.1:8787/v1", mediaToken = true
```

### 6.3 必ず stage を先に

```bash
# 1. stage ホスト向けのツリー
Scripts/journey_publish.py --src out/2026-12-01 --set cloud --abbr CS \
    --base-url https://journey-api-stage.kwiksher.workers.dev/v1
Scripts/journey_publish.py --check

# 2. stage バケットへアップロード
export JOURNEY_RCLONE_REMOTE=r2 JOURNEY_R2_BUCKET=journey-media-stage
Scripts/journey_publish.py --upload

# 3. T-7.6 が実行時に発行するまでの暫定: ジャーニーごとの静的トークン
Scripts/stage_token.py --id <journey-id> --secret-from .env.stage
Scripts/stage_token.py --check --secret-from .env.stage

# 4. stage でアプリを動かす
#    Solar2D/main.lua: env.target = "stage"   →  kwik run .
```

stage を通さずに本番へ出たジャーニーは、実機に一度も取得されていません。

`devTokens` のキーは**バケットパス上の id**（`2026-12-05`）で、アプリがローカルに持つ名前空間付き
キー（`cloud__en__2026-12-05`）ではありません。トークン自体は**リポジトリに入れません**。デプロイ
ごとのチケットなので、`stage_token.py` が gitignore された
`custom/config/env/stage_tokens.lua` に書き、`stage.lua` はそれが存在するときだけ読み込みます。Worker はトークンの `sub` をパスのその部分と比較し、
`downloader.lua` はカタログのパスからそれを取り出します。2026-12-05 の実測: `target=stage`、
`catalog=fetched sets=2 journeys=2`、続いて `meta 839 B / html 1054 B / mp4 17071 B` がすべて
`verified=true` で `fsm … → complete`（`docs/KNOWN-ISSUES.md` §28、証拠画像
`docs/evidence/journey-store/stage-archive-real-journeys.png`）。

### 6.4 昇格チェックリスト

```
[ ] journey_publish.py --check が 0 で終わる
[ ] バケットの catalog.json に新しい id があり、latest が実在のエントリを指す
[ ] curl -I https://<host>/v1/catalog                    → ETag がある
[ ] curl -I https://<host>/v1/thumbs/<id>.jpg            → トークン無しで 200
[ ] curl -I https://<host>/v1/journeys/<id>/journey.mp4  → トークン無しで 403
[ ] stage のアプリ: 購入 → ダウンロード → 表示 → 回転 → オフラインで再表示
[ ] 本番のアプリ: 同上、加えてクリーンインストールでの復元を 1 回
[ ] `git status`、アプリバンドル、`wrangler.toml` に新しい秘密情報が無い
```

出荷ビルドに決して入れてはいけない 2 つは `mockEntitled = true` と `mediaToken` の欠落です。
`prod.lua` では両方ロックされ、起動時にも検査されます。

### 6.5 本番ビルドの前に埋めるもの

`Solar2D/custom/config/env/prod.lua` を編集します（公開識別子のみ。秘密情報は入れません）。

* `apiBase` — カスタムドメイン。
* `polarOrgId` — 実際の組織 UUID（リポジトリではプレースホルダー）。
* `products.polar` — 本番のプロダクト id。`products.apple` / `.google` はストアの登録と一致させる。
* `mediaToken = true`、`mockEntitled = false`、`verifyAll = false`、`logLevel = "warn"` はそのまま。

---

## 7. デバイス向けビルド

```bash
kwik icon check                 # サイズと iOS の透過禁止規則
kwik icon install               # Solar2D/ へコピー（アイコン、起動画面、スプラッシュ）

Scripts/device_build.sh prepare # Lua ではないプラグインの 2 つのツリーを隠す（隠さないと
                                # ビルドがそれらをコンパイルしようとして失敗します）→ ビルド → restore
Scripts/device_build.sh status
```

その後 `Solar2D/` で:

```lua
-- config.lua: adaptive はデスクトップ Simulator 用。デバイスビルドは letterbox
scale = "letterbox"
```

```lua
-- main.lua
env.mode   = "production"       -- エディタ用の装飾なし、Kwik エディタも読み込まない
env.target = "prod"             -- テスト中は "stage"
```

購入の偽装は環境テーブルの `storeDebug` で決まります（`R-40`）。Simulator は常に偽装し、実機は
`stage.lua` が `storeDebug = true` なので **iPad のベータでも Apple アカウント不要**で UNLOCK が動きます
（`iap_badger` が「debug mode on device」の警告ダイアログを出し、ログにも
`store FAKING PURCHASES` と残ります）。`prod.lua` は `false` のままにしてください。

`Solar2D/build.settings` のうち、次の 4 つはテンプレート既定値なので出荷前に直してください。

| キー | 現在 | 必要なこと |
| --- | --- | --- |
| `android.usesPermissions` | `INTERNET` が**コメントアウト** | コメントを外す。無いと実機でカタログ取得もダウンロードも失敗します |
| `iphone.plist.CFBundleDisplayName` / `CFBundleName` | `"MyApp"` / `"NyApp"` | アプリ名 |
| バンドル id | Solar2D のビルドダイアログで設定 | ストアの登録、`custom/journey/config.lua` の `M.BUNDLE` / `M.PRODUCT` / `M.ITEM` と一致させる |
| `com.android.vending.BILLING` | コメントアウト | Android の IAP を出すときに外す（`OQ-6`） |

向きはすでに正しく、`portrait`, `landscapeLeft`, `landscapeRight` の 3 つです。`portraitUpsideDown`
は意図的に外しています（このブックにそのレイアウトはありません）。

ビルドは通常どおり Solar2D Simulator の *Build → iOS/Android*、または CI の Solar2D ツールで
行います。アプリは iOS 優先で、Android は未決定事項です（`OQ-6`）。

`Solar2D/App/journey/` のページは Photoshop exporter の出力です。手で編集しないでください。
`kwik new` が exporter を `UXP/com.kwiksher.kwik5.exporter_PS.ccx` に置いているので、一度
ダブルクリックして Photoshop にインストールします。

---

## 8. 困ったとき

| 症状 | 原因 / 対処 |
| --- | --- |
| `kwik: . is not a kwik project` | `.kwik/project.json` が無い。親ディレクトリで `kwik new <dir> --force`（§2） |
| デバイスビルドが `resources/template/pageX.lua` で止まる | プラグインが Mustache テンプレートを `*.lua` として同梱しています。`Scripts/device_build.sh prepare` を実行（§7、`KNOWN-ISSUES` §30） |
| iPad で `module '…' not found` | プラグインとベンダーライブラリについては修正済みですが、この種の問題は再発しえます。端末ビルドは 1 つのアーカイブ内で `require(name)` を `name.lu` として解決するため、名前と平坦化後のパスが一致しないモジュールは到達できません。`Scripts/archive_audit.py` が一覧を出します（`KNOWN-ISSUES` §31） |
| `latest` が真っ白でエラーも出ない | ページキャッシュから戻ったページでレイヤーの `create` が再実行されない（`KNOWN-ISSUES` §22）。`custom/journey/native_dir.lua` で修正済み。古いビルドでないか確認 |
| 動画/レポートがずれた位置に描かれる | ネイティブビューは中心指定で、生成後のリサイズ不可（`KNOWN-ISSUES` §19, §23）。回転は再レイアウトではなく再生成 |
| ビューアの背後にページが見える | 背景は**セーフエリア**全体を覆う必要があり、ビューア表示中はページ側のチップ行を隠す（`JOURNEY-STORE-UI.md` §4.0、`KNOWN-ISSUES` §26） |
| 開発レーンでダウンロードが 403 | トークン必須。`--require-token` で起動し、`dev.lua` の `mediaToken = true` を保つ |
| Simulator で購入が成立しない | `iap_badger` のデバッグモードが購入を偽装する。在庫ファイルは `Documents/journey_store.txt`（`KNOWN-ISSUES` §15） |
| 購入成功後もペイウォールが残る | 購入後にシートを閉じていなかった。成功時に `closeModal()`、さらに遅れて届いた価格応答が再表示しないよう世代番号でガード（`KNOWN-ISSUES` §34） |
| 購入したのにカードが LOCKED のまま | ゲートは開いたがグリッドに伝わっていない。ロックを再計算するのは `stores:setEntitled()`（`KNOWN-ISSUES` §33） |
| stage で `lastError: "http 403"` | Worker がメディアトークンを拒否しています。`wrangler secret put SIGNING_SECRET --env stage` と `stage_tokens.lua` のトークンが食い違っている（シークレットを回すと、既に配布済みのビルドに入っているトークンは全部無効になります）。シークレットが固まったら `Scripts/stage_token.py --id <journey-id> --secret-from .env.stage` で再発行（`KNOWN-ISSUES` §32） |
| 実機のログを見たい | `print` は `NSLog` として統合ログに載ります。`uvx --from pymobiledevice3 pymobiledevice3 syslog live --udid <udid>`（Console.app の実機ビューでも同じ）。`devicectl device process launch --console` には Lua ローダの `io.stderr` しか出ず、`print` は出ません（`KNOWN-ISSUES` §32） |
| iPad ベータで Apple アカウント無しに UNLOCK したい | 環境テーブルの `storeDebug = true`（`stage.lua`）。実機では `iap_badger` が警告ダイアログを出し、ログは `store FAKING PURCHASES`（`R-40`、`KNOWN-ISSUES` §32） |
| カタログ取得に失敗しても動く | 同梱ジャーニーがフォールバック。起動ログの `catalog=error reason=network` が手がかり |

完全な一覧は [`docs/KNOWN-ISSUES.md`](docs/KNOWN-ISSUES.md)。推測ではなく計測に基づく記録です。

---

## 9. 読む順序

1. [`docs/JOURNEY-STORE-REQUIREMENTS.md`](docs/JOURNEY-STORE-REQUIREMENTS.md) — 満たすべき要件。
2. [`docs/JOURNEY-STORE-DESIGN.md`](docs/JOURNEY-STORE-DESIGN.md) — 設計。§4 データ契約、§11 セキュリティ、§12 パブリッシュ。
3. [`docs/JOURNEY-STORE-ENVIRONMENTS.md`](docs/JOURNEY-STORE-ENVIRONMENTS.md) — dev / stage / 本番。
4. [`docs/JOURNEY-STORE-UI.md`](docs/JOURNEY-STORE-UI.md) — 領域・数値・画面。
5. [`docs/JOURNEY-STORE-PLAN.md`](docs/JOURNEY-STORE-PLAN.md) — タスク（Phase 7 の Worker を含む）。
6. [`docs/KNOWN-ISSUES.md`](docs/KNOWN-ISSUES.md) — 罠と証拠。
7. [`SKILL.md`](SKILL.md) — ブック／パイプラインの契約（ページ、動画、ogv、検証ゲート）。

## コントリビュート

[`CONTRIBUTING.md`](CONTRIBUTING.md)、[`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md)。Kwik の**使い方**の
質問はマニュアルへ: https://github.com/Kwik-Dev/kwik5-document。脆弱性は
[`SECURITY.md`](SECURITY.md) へ。公開 issue には書かないでください。

## ライセンス

MIT — [`LICENSE`](LICENSE) を参照。
