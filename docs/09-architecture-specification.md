# 09. アーキテクチャ仕様書

システム構成・技術スタック・インフラ・デプロイ方針を定義する。

## システム構成

DB コンテナ群 + 各 DB を覗く Web クライアントの2レイヤー構成。Docker Compose で管理する。

```
┌─────────────────────── network: infra-net ───────────────────────┐
│                                                                   │
│  [DB]                          [Client (Web UI)]                  │
│  mssql    1433  ─┐                                                │
│  mysql    3306  ─┼──────────►  adminer        :8080              │
│  postgres 5432  ─┘                                                │
│  mongodb  27017 ───────────►  mongo-express   :8081              │
│  dynamodb 8000  ───────────►  dynamodb-admin  :8001              │
│  redis    6379  ───────────►  redisinsight    :5540              │
│                                                                   │
└───────────────────────────────────────────────────────────────────┘
   ホスト PC からは localhost:<ポート>、コンテナ間はサービス名で接続
```

- **compose 分割**: 各 DB / クライアントを `databases/<db>/compose.yaml` `clients/<name>/compose.yaml` に独立記述。
- **集約**: ルート `compose.yaml` が `include` で全ファイルを束ねる（単一composeと個別composeを二重管理なしで両立）。
- **共有ネットワーク**: 全 compose が `name: infra-net` を明示宣言。Docker ネットワーク名はグローバルなため、どの起動方法でも同一ネットワークに合流する（`docker network create` の事前作成は不要）。
- **profile による選択起動**: 各サービスに DB 単位（`mysql` 等）＋グループ（`sql` / `nosql` / `monitoring` / `logging` / `all` 等）の profile を付与。profile 未指定では何も起動しない。ワンショットのツール（k6）は `all` に含めない。
- **永続化**: 各 DB は名前付きボリューム（`infra-<db>-data`）に永続化。

## 技術スタック

| 種別 | イメージ |
|------|---------|
| MSSQL | `mcr.microsoft.com/mssql/server:2022-CU27-ubuntu-22.04` |
| MySQL | `mysql:8.4.13` |
| MariaDB | `mariadb:11.4.14` |
| PostgreSQL | `postgres:17.12` |
| MongoDB | `mongo:8.0.40`（8.0 系。EOL 2029-10） |
| DynamoDB Local | `amazon/dynamodb-local:3.3.2` |
| Redis | `redis:7.4.12-alpine` |
| pgvector | `pgvector/pgvector:0.8.7-pg17`（postgres17 + vector 拡張） |
| RustFS (S3互換) | `rustfs/rustfs:1.0.7`（旧 MinIO。上流 archive・公式イメージ取得不能のため置き換え） |
| Kafka | `apache/kafka:4.4.0` |
| RabbitMQ | `rabbitmq:4.4.1-management` |
| Mailpit | `axllent/mailpit:v1.34.1` |
| OpenSearch | `opensearchproject/opensearch:2.19.8` |
| BigQuery emulator | `ghcr.io/goccy/bigquery-emulator:0.8.1` |
| LocalStack (AWS) | `localstack/localstack:3.8.1`（:latest は無料でも auth token 必須のため固定） |
| Prometheus | `prom/prometheus:v3.16.0` |
| Grafana | `grafana/grafana:13.4.0` |
| Loki | `grafana/loki:3.7.11` |
| Tempo | `grafana/tempo:2.10.10` |
| Fluentd | `infra-fluentd:v1.20.1-loki1.3.0`（`fluent/fluentd:v1.20.1-debian-1.3` + `fluent-plugin-grafana-loki` 1.3.0 をローカルビルド。公式 Loki プラグイン同梱イメージは amd64 専用のため） |
| k6 | `grafana/k6:2.4.0` |
| Adminer | `adminer:5.5.1` |
| Mongo Express | `mongo-express:1.0.2` |
| dynamodb-admin | `aaronshaf/dynamodb-admin:5.3.4` |
| RedisInsight | `redis/redisinsight:3.10.2` |
| Kafka UI | `kafbat/kafka-ui:v1.5.1`（開発停止した provectuslabs/kafka-ui の後継フォーク） |
| OpenSearch Dashboards | `opensearchproject/opensearch-dashboards:2.19.7` |

> OpenSearch / RustFS / Kafka / Mailpit / Loki / Tempo / Fluentd / k6 / BigQuery emulator / LocalStack はローカル動作の OSS・エミュレータで、実クラウドに接続せず課金は発生しない（OpenSearch・RustFS は Apache-2.0、LocalStack は無料の Community 版）。

オーケストレーション: Docker Compose v2.20+（`include` 機能）。

## インフラ構成

- ローカル開発機の Docker Engine 上で動作。外部クラウド依存なし。
- ネットワーク `infra-net`（bridge）、各 DB は名前付きボリューム。
- 認証情報・ポートは `.env`（`.env.example` をコピー）で集中管理。`.env` は Git 管理外。
- **ホストポートは全サービス `127.0.0.1` バインド**。`localhost` からの接続は不変で、同一LAN上の他端末からはアクセス不可（詳細は docs/06）。
- **可観測性 (Observability)**: メトリクス(Prometheus) / ログ(Loki) / トレース(Tempo) の3本柱を Grafana に集約。データソースは起動時に自動プロビジョニング。アプリは OTLP(4317/4318) で Tempo にトレースを送れる。
- **ログ収集**: Fluentd が forward(24224) / HTTP(9880) でログを受け、Loki へ push する（`job="fluentd"`・`fluentd_tag` ラベル）。`logging` profile で Fluentd + Loki + Grafana のログ経路のみを起動できる。バッファはメモリのみ（永続化なし）。
- **負荷試験（tools/）**: k6 はワンショットのジョブとして `tools/k6/` に置き、`make k6`（`docker compose run --rm`）で実行する。結果は Prometheus へ remote write（受信口 `--web.enable-remote-write-receiver`）し、Grafana にプロビジョニングした「k6 Load Test」ダッシュボードで見る。常駐しないため `all` profile には含めない。
- **役割分離**: ベクトル検索は通常 postgres と別コンテナ(`pgvector`・ポート5433)に分離し、業務DBと資源/責務を混在させない。

## デプロイ / CI-CD

<!-- 本テンプレはローカル検証が主目的。CI 連携が必要なら起動方法・ヘルスチェック待機を記述する -->

- **Validate（`.github/workflows/validate.yml`）**: PR と main への push で、構成の検証スクリプト（`validate-compose.sh` / `validate-gitignore.sh` / `test-check-secret-files.sh`）を実行する。どれも Docker デーモン不要。ワークフローレベルの `paths` で絞らない。
- **Secret scan（`.github/workflows/secret-scan.yml`）**: PR と main への push で、秘匿ファイルの追跡（ファイル名: `scripts/check-secret-files.sh`）と秘密の混入（内容・全履歴: gitleaks）を検査する。ワークフローレベルの `paths` で絞らない（必須チェックに入れたときに pending で止まらないようにするため）。詳細は [06 セキュリティ仕様書](06-security-specification.md)。

## 補足: ポート割り当て

| サービス | ホストポート |
|---------|-------------|
| MSSQL | 1433 |
| MySQL | 3306 |
| PostgreSQL | 5432 |
| pgvector | 5433 |
| MongoDB | 27017 |
| DynamoDB Local | 8000 |
| Redis | 6379 |
| Adminer | 8080 |
| Mongo Express | 8081 |
| dynamodb-admin | 8001 |
| RedisInsight | 5540 |
| RustFS API / Console | 9000 / 9001 |
| MariaDB | 3307 |
| Kafka | 9092 |
| Kafka UI | 8082 |
| RabbitMQ AMQP / 管理UI | 5672 / 15672 |
| BigQuery emulator REST / gRPC | 9050 / 9060 |
| LocalStack | 4566 |
| Mailpit SMTP / Web UI | 1025 / 8025 |
| OpenSearch | 9200 |
| OpenSearch Dashboards | 5601 |
| Prometheus | 9090 |
| Grafana | 3000 |
| Loki | 3100 |
| Tempo HTTP / OTLP gRPC / OTLP HTTP | 3200 / 4317 / 4318 |
| Fluentd forward (TCP/UDP) / HTTP | 24224 / 9880 |
| k6 | —（送信側のためホストポートなし） |

> 全ポートはホスト側 `127.0.0.1` にバインドする（例: `127.0.0.1:5432:5432`）。
