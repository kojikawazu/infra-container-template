# infra-container-template

練習・検証・テンプレ用のインフラコンテナ群（RDB / NoSQL / KVS / ベクトルDB / メッセージング / 検索 / オブジェクトストレージ / 監視・ログ収集 / 負荷試験 / クラウドエミュレータ）と、各サービスを覗く Web クライアントを Docker Compose で一括管理するテンプレート。

## 概要

- 各サービスは `<カテゴリ>/<名前>/compose.yaml` に独立記述。ルートの `compose.yaml` が `include` で束ねる。
- **単一composeでまとめて** も **個別composeで単体** でも起動できる（定義は二重管理なし）。
- `profile` で「必要なサービス + そのクライアント」だけを選択起動。
- 全コンテナが共有ネットワーク `infra-net` に参加し、クライアントはサービス名で解決する。
- **ホストポートは `127.0.0.1` バインド**。`localhost` からは従来どおり接続でき、同一LAN上の他端末からは見えない（[docs/06-security-specification.md](docs/06-security-specification.md) 参照）。

| サービス | クライアント (Web UI) | profile |
|----|----------------------|---------|
| MSSQL (1433) | Adminer → http://localhost:8080 | `mssql` `sql` `all` |
| MySQL (3306) | Adminer → http://localhost:8080 | `mysql` `sql` `all` |
| MariaDB (3307) | Adminer → http://localhost:8080 | `mariadb` `sql` `all` |
| PostgreSQL (5432) | Adminer → http://localhost:8080 | `postgres` `sql` `all` |
| pgvector (5433) | — (psql / クライアントライブラリ) | `pgvector` `vector` `all` |
| MongoDB (27017) | Mongo Express → http://localhost:8081 | `mongodb` `nosql` `all` |
| DynamoDB Local (8000) | dynamodb-admin → http://localhost:8001 | `dynamodb` `nosql` `all` |
| Redis (6379) | RedisInsight → http://localhost:5540 | `redis` `all` |
| OpenSearch (9200) | OpenSearch Dashboards → http://localhost:5601 | `opensearch` `search` `all` |
| RustFS / S3互換 (9000) | 内蔵コンソール → http://localhost:9001/rustfs/console/ | `rustfs` `storage` `all` |
| Kafka (9092) | Kafka UI → http://localhost:8082 | `kafka` `messaging` `all` |
| RabbitMQ (5672) | 管理UI内蔵 → http://localhost:15672 | `rabbitmq` `messaging` `all` |
| Mailpit (SMTP 1025) | http://localhost:8025 | `mailpit` `all` |
| Prometheus (9090) | (Web UI 内蔵・remote write 受信あり) | `prometheus` `monitoring` `all` |
| Grafana (3000) | http://localhost:3000（データソース・k6 ダッシュボード自動登録）| `grafana` `logging` `monitoring` `all` |
| Loki (3100) | Grafana から参照（ログ）| `loki` `logging` `monitoring` `all` |
| Tempo (3200 / OTLP 4317・4318) | Grafana から参照（トレース）| `tempo` `monitoring` `all` |
| Fluentd (forward 24224 / HTTP 9880) | Grafana から参照（ログを Loki へ転送）| `fluentd` `logging` `monitoring` `all` |
| k6（ワンショット・ホストポートなし） | Grafana「k6 Load Test」ダッシュボード（結果は Prometheus へ remote write）| `k6`（`all` に含まない） |
| BigQuery emulator (REST 9050 / gRPC 9060) | — (クライアントライブラリ) | `bigquery` `emulator` `all` |
| LocalStack / AWS (4566) | — (`aws --endpoint-url`) | `localstack` `emulator` `all` |

> OpenSearch / RustFS / Kafka / Mailpit / Loki / Tempo / Fluentd / k6 / BigQuery emulator / LocalStack はすべて**ローカル動作の無料 OSS / エミュレータ**。実クラウドには接続せず課金は発生しない（OpenSearch・RustFS は Apache-2.0、LocalStack は Community 版）。

## セットアップ

前提: Docker Engine + Docker Compose v2.20 以上（`include` 機能を使用）。構成の検証スクリプトを手元で動かす場合は jq も使う。

```bash
cp .env.example .env   # 認証情報・ポートを必要に応じて編集
```

## 使い方

### まとめて起動（profile で選択）

profile 未指定では何も起動しない（意図的な選択を強制）。

```bash
docker compose --profile postgres up -d   # Postgres + Adminer
docker compose --profile sql up -d        # MSSQL/MySQL/MariaDB/PostgreSQL + Adminer
docker compose --profile nosql up -d      # MongoDB/DynamoDB + 各GUI
docker compose --profile storage up -d    # RustFS (S3互換)
docker compose --profile messaging up -d  # Kafka + Kafka UI + RabbitMQ
docker compose --profile mailpit up -d    # Mailpit (メール送信テスト)
docker compose --profile search up -d     # OpenSearch + Dashboards
docker compose --profile vector up -d     # pgvector
docker compose --profile emulator up -d   # BigQuery / LocalStack
docker compose --profile monitoring up -d # Prometheus + Grafana + Loki + Tempo + Fluentd
docker compose --profile logging up -d    # Fluentd + Loki + Grafana（ログ経路のみ）
docker compose --profile all up -d        # 全部（ワンショットの k6 は除く）

docker compose --profile all down         # 停止＆削除（データは残る）
docker compose --profile all down -v      # データごと完全削除
```

Makefile のショートカットも利用可:

```bash
make up p=postgres   # = docker compose --profile postgres up -d
make logs p=mysql    # ログ追従
make ps              # 起動中一覧
make clean           # データごと削除
make k6              # k6 負荷試験（= make k6 s=sample.js）
```

### 負荷試験（k6）

k6 は常駐せず、試験が終わると終了するワンショットのジョブ。`make k6` が Prometheus / Grafana を起動してから試験を実行し、終了後にコンテナを削除する。

```bash
make k6                                              # tools/k6/scripts/sample.js を実行
make k6 s=my-test.js                                 # tools/k6/scripts/my-test.js を実行
K6_TARGET_URL=http://host.docker.internal:8080/ make k6   # ホスト PC のアプリを試験
```

結果は http://localhost:3000 の「k6 Load Test」ダッシュボード（`infra-template` フォルダ）で見る。詳しくは [docs/guides/21-k6.md](docs/guides/21-k6.md)。

> Fluentd は初回起動時にイメージをビルドする（`monitoring/fluentd/Dockerfile`。Loki 出力プラグイン入り）。

### 個別 compose で単体起動

ルートディレクトリから `-f` で対象ファイルを指定（`.env` はそのまま使われる）:

```bash
docker compose -f databases/mysql/compose.yaml up mysql
docker compose -f clients/adminer/compose.yaml up adminer
```

### クライアントからの接続情報

| クライアント | 接続先ホスト | 補足 |
|---|---|---|
| Adminer | `mssql` / `mysql` / `postgres` | ログイン画面の「サーバ」にサービス名を入力 |
| Mongo Express | 自動接続 | Basic認証 `MONGO_EXPRESS_USER` / `_PASSWORD`（既定 admin/admin） |
| dynamodb-admin | 自動接続 | エンドポイント `http://dynamodb:8000` |
| RedisInsight | `redis` (6379) | DB追加時に `REDIS_PASSWORD` を入力 |
| OpenSearch Dashboards | 自動接続 | 接続先 `http://opensearch:9200`（開発用にセキュリティ無効） |
| pgvector | `pgvector` (5432) | アプリからは `pgvector:5432`、ホストからは `localhost:5433` |
| Mailpit | SMTP `mailpit:1025` | アプリの SMTP 送信先に指定。受信は http://localhost:8025 |
| Fluentd | forward `fluentd:24224` / HTTP `fluentd:9880` | 受け取ったログを Loki へ転送。Docker ログドライバからは `localhost:24224` |

> コンテナ間はサービス名（`mysql` 等）で接続、ホスト PC からは `localhost:<ポート>` で接続する。

### CLI で覗く（GUI 不要な場合）

```bash
docker exec -it infra-postgres psql -U appuser -d appdb
docker exec -it infra-mysql mysql -u appuser -p appdb
docker exec -it infra-redis redis-cli -a redispass
docker exec -it infra-mongodb mongosh -u root -p rootpass
```

### 初期化スクリプト（initdb）

PostgreSQL / MySQL / MariaDB / pgvector は、`databases/<DB>/initdb/` 直下の `*.sql` / `*.sh` を**初回起動時（ボリュームが空のとき）だけ**ファイル名順に実行する。スキーマ作成・シードの再現に使うため、これらは**通常どおり Git で追跡する**。

実データや秘密情報を含む初期化はコミットしない。次の名前にすると `.gitignore` で除外される:

| 置き方 | 例 | 扱い |
|---|---|---|
| `*.sql` / `*.sh` | `001-schema.sql` / `002-seed.sh` | 追跡する（チームで共有） |
| `*.local.*` | `900-seed.local.sql` / `900-import.local.sh` | 除外（手元専用。実行はされる） |
| 圧縮 dump・pg_dump カスタム形式 | `dump.sql.gz` / `.xz` / `.zst` / `.bz2` / `.dump` | 除外（実データ・大容量） |

> entrypoint は initdb **直下**しか実行しないため、手元専用のファイルはサブディレクトリではなく `.local.` の接尾辞で区別する。
>
> **pgvector は `02-` 以降の番号を付ける**。テンプレ提供の `01-enable-vector.sql`（`CREATE EXTENSION vector`）より先に実行されると `vector` 型が使えない。ファイル名順では `001-schema.sql` も `01-enable-vector.sql` より**前**に並ぶので注意。

### 構成の検証

Docker デーモン不要。終了コードで合否を返す。PR と main への push では `.github/workflows/validate.yml` が同じスクリプトを実行する。

```bash
bash scripts/validate-compose.sh         # compose の解決・profile のサービス集合・ポート公開範囲・権限・環境変数と .env.example・イメージタグ 等（要 jq）
bash scripts/validate-gitignore.sh       # 追跡すべきファイル（initdb のスクリプト）と除外すべきファイル（鍵・.env 等）の判定
bash scripts/check-secret-files.sh       # 鍵・認証情報・.env が Git に入る経路に無いか（CI と同じ判定）
bash scripts/test-check-secret-files.sh  # 上の検査スクリプト自体のテスト
```

### 秘匿情報の混入検出（CI）

`.github/workflows/secret-scan.yml` が PR と main への push のたびに 2 段で検査する。

| ジョブ | 見るもの | 検出例 |
|---|---|---|
| Secret files (by name) | 追跡済みファイルの名前（`scripts/check-secret-files.sh`） | `config/master.key` / `certs/server.pem` / `front/.env.local` |
| Secret content (gitleaks) | 全履歴の内容（gitleaks） | `.crt` に紛れた秘密鍵、コードに直書きしたトークン |

> 鍵・`.env` は `.gitignore` でも除外しているが、`.gitignore` は追跡済みのファイル（`git add -f` 等）には効かない。**一度 push した秘密は履歴から消えないため、検出されたら鍵・トークンをローテーションする**。公開証明書は `*.crt` / `*.cer`、公開鍵は `*.pub` で置けば追跡できる（`*.pem` は秘密鍵も入りうるため一律に除外）。

## ディレクトリ構成

```
.
├── compose.yaml              # include で全composeを束ねる
├── .env.example              # 認証情報・ポート定義
├── Makefile                  # 操作ショートカット
├── databases/
│   ├── mssql/  mysql/  mariadb/  postgres/  mongodb/  dynamodb/  redis/  pgvector/
│   │   └── compose.yaml      # 各DB（単独起動可）
│   ├── {mysql,mariadb,postgres}/initdb/   # 初回起動時に実行する *.sql / *.sh（Git で追跡。手元専用は *.local.sql）
│   └── pgvector/initdb/      # vector 拡張を有効化（テンプレ提供スクリプト）。追加スクリプトの扱いは同上
├── storage/rustfs/           # S3互換オブジェクトストレージ（旧 MinIO）
├── messaging/                # kafka/  rabbitmq/  メッセージング
├── mail/mailpit/             # メール送信テスト（SMTP受信→Web UI）
├── search/opensearch/        # 全文検索エンジン（Elasticsearch互換）
├── emulators/                # bigquery/  localstack/  クラウドエミュレータ
├── monitoring/               # prometheus/  grafana/  loki/  tempo/  fluentd/  監視・ログ収集（自動プロビジョニング）
├── tools/k6/                 # 負荷試験（ワンショット）・scripts/ に試験スクリプト
├── scripts/
│   ├── validate-compose.sh   # 構成検証テスト（docker compose config）
│   ├── validate-gitignore.sh # .gitignore 検証テスト（git check-ignore）
│   ├── check-secret-files.sh # 秘匿ファイルの混入検査（CI でも実行）
│   ├── test-check-secret-files.sh  # 上の検査のテスト
│   └── testdata/             # 秘匿ファイル / 紛らわしいが追跡してよいファイルの代表パス（上記テストで共有）
├── .github/workflows/
│   ├── validate.yml          # 構成の検証スクリプトを PR で実行
│   └── secret-scan.yml       # 秘匿情報の混入検出（ファイル名 + gitleaks）
└── clients/
    └── adminer/  mongo-express/  dynamodb-admin/  redisinsight/  kafka-ui/  opensearch-dashboards/
        └── compose.yaml      # 各クライアント
```

詳細な設計は [docs/09-architecture-specification.md](docs/09-architecture-specification.md) を参照。

## 学習ガイド（コンテナ別）

各サービスの「概要・目的・起動・接続・使用例・アプリ実装（CLI / TypeScript / Python）」を 1 サービス 1 ファイルでまとめた学習用ドキュメントを用意している。
まずは [docs/guides/00-index.md](docs/guides/00-index.md) から目的のコンテナを選ぶ。

ガイドに出てくる用語（`profile` / named volume / トピック / スクレイプ など）は [docs/guides/99-glossary.md](docs/guides/99-glossary.md) に逆引きでまとめてある。

## AI エージェント向けルール

開発ルールの正本は [`.claude/rules/`](.claude/rules/) です。Claude Code は [`CLAUDE.md`](CLAUDE.md) から、Codex は [`AGENTS.md`](AGENTS.md) から同じルールを参照します。ルール本文は各入口へ複製しません。

| 対象 | 入口ファイル |
|---|---|
| Claude Code | [`CLAUDE.md`](CLAUDE.md) |
| Codex | [`AGENTS.md`](AGENTS.md) |
| ルール本文（正本） | [`.claude/rules/`](.claude/rules/) |

現時点でルールはすべてリポジトリ全体に適用され、パス別（ディレクトリ限定）のルールはありません。

## ライセンス

[MIT License](LICENSE) で公開している。
