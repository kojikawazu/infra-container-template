# Loki (ログ集約) 学習ガイド

> 一覧に戻る → [docs/guides/00-index.md](./00-index.md)

## 1. 概要

| 項目 | 値 |
|------|----|
| イメージ | `grafana/loki:3.7.11` |
| コンテナ名 | `infra-loki` |
| カテゴリ | 監視（ログ集約） |
| profile | `loki` / `logging` / `monitoring` / `all` |
| ホストポート | `3100`（`127.0.0.1` バインド） |
| Web クライアント | なし（[Grafana](./17-grafana.md) から参照） |

Loki は「Prometheus のログ版」と呼ばれる軽量なログ集約システム。ログ全文をインデックスせず**ラベルだけをインデックス**するため低コスト。可観測性3本柱の「ログ」を担当し、閲覧は [Grafana](./17-grafana.md) の Explore / LogQL で行う。

## 2. 目的・ユースケース

- 複数コンテナ/サービスのログを一元集約
- LogQL によるログ検索・フィルタ・集計
- メトリクス（Prometheus）・トレース（Tempo）とログを Grafana で相関分析

## 3. 起動方法

```bash
docker compose --profile loki up -d          # Loki のみ（閲覧用の Grafana も要るなら --profile logging / monitoring）
make up p=monitoring
docker compose -f monitoring/loki/compose.yaml up loki   # 単独
```

- 単独では UI を持たない。**Grafana の Explore でデータソース `Loki` を選ぶ**と閲覧できる（自動登録済み）。

## 4. 接続情報

| 接続元 | エンドポイント |
|--------|----------------|
| ホスト PC | `http://localhost:3100` |
| コンテナ間（Grafana/送信側から） | `http://loki:3100` |

| `.env` キー | 既定値 | 用途 |
|-------------|--------|------|
| `LOKI_PORT` | `3100` | HTTP API（push / query）ポート |

- 単一ノード構成では同梱の `local-config.yaml` で十分動く（追加設定不要）。
- データは `infra-loki-data` に永続化。イメージ同梱の `/etc/loki/local-config.yaml`（上流の `cmd/loki/loki-docker-config.yaml`）は `path_prefix: /loki` で、chunks / WAL / インデックスはすべて `/loki` の下に書かれる。ボリュームはここにマウントしている。
  - 上流リポジトリの `cmd/loki/loki-local-config.yaml`（`/tmp/loki`）はバイナリを直接動かすための別ファイルで、イメージでは使われない。これを見て `/tmp/loki` にマウントし直すと、かえって永続化されなくなる。
  - 永続化を自分で確かめる手順:

    ```bash
    # ログを送る → コンテナを作り直す（ボリュームは残す）→ 同じログが返れば永続化されている
    curl -s -H 'Content-Type: application/json' -X POST http://localhost:3100/loki/api/v1/push \
      -d "{\"streams\":[{\"stream\":{\"job\":\"persist-check\"},\"values\":[[\"$(date +%s)000000000\",\"hello\"]]}]}"
    docker compose --profile loki down && docker compose --profile loki up -d
    curl -s http://localhost:3100/ready   # 最初の問い合わせから 15 秒後に ready
    curl -s -G http://localhost:3100/loki/api/v1/query_range --data-urlencode 'query={job="persist-check"}'
    ```

## 5. 使用例（CLI / push & query API）

```bash
# 準備確認
curl http://localhost:3100/ready          # "ready" が返れば受付可能

# ログを1件 push（タイムスタンプはナノ秒の文字列。秒に 0 を 9 桁付ける。
# `date +%s%N` は古い macOS の date が %N を解釈せず "N" を出すため使わない）
curl -X POST http://localhost:3100/loki/api/v1/push \
  -H 'Content-Type: application/json' \
  -d '{"streams":[{"stream":{"app":"demo"},"values":[["'"$(date +%s)000000000"'","hello loki"]]}]}'

# クエリ（LogQL）
curl -G http://localhost:3100/loki/api/v1/query_range \
  --data-urlencode 'query={app="demo"}'
```

## 6. アプリへの実装（TypeScript / Node.js）

アプリログを Loki に送るには専用トランスポートを使う（push 型）。

```bash
npm install winston winston-loki
```

```ts
import winston from "winston";
import LokiTransport from "winston-loki";

const logger = winston.createLogger({
  transports: [
    new LokiTransport({
      host: process.env.LOKI_HOST ?? "http://localhost:3100", // コンテナ間は http://loki:3100
      labels: { app: "demo" },
      json: true,
    }),
  ],
});

logger.info("hello loki"); // Grafana の Explore で {app="demo"} で検索できる
```

## 7. アプリへの実装（Python）

```bash
pip install python-logging-loki
```

```python
import logging
from logging_loki import LokiHandler

handler = LokiHandler(
    url="http://localhost:3100/loki/api/v1/push",  # コンテナ間は http://loki:3100
    tags={"app": "demo"},
    version="1",
)
logger = logging.getLogger("demo")
logger.addHandler(handler)
logger.error("hello loki")  # Grafana の Explore で {app="demo"}
```

## 8. つまずきポイント・Tips

- **全文インデックスではない**: Loki はラベル（`{app="demo"}`）で絞ってから本文を grep する設計。ラベル設計が検索性を左右する。ラベルの種類を増やしすぎない。
- **healthcheck は無い**: 3.7 系のイメージは distroless（`sh` も `wget` も無い）で、コンテナ内から状態を確かめる手段が無いため、compose に healthcheck を置いていない。`docker compose ps` に `healthy` は出ないので、起動確認は `curl http://localhost:3100/ready` で行う。最初の問い合わせから 15 秒間は `Ingester not ready: waiting for 15s after being ready` が返る（異常ではない）。
- **閲覧は Grafana**: Loki 単体に UI はない。`--profile monitoring` で Grafana ごと起動する。
- **`localhost` と `loki` の取り違え**: ホストのアプリは `localhost:3100`、コンテナ内は `loki:3100`。
- **コンテナログを丸ごと集めたい場合**: 同梱の [Fluentd](./20-fluentd.md) を使う（Docker の fluentd ログドライバ → Fluentd → Loki）。`--profile logging` で Fluentd + Loki + Grafana がまとめて起動する。Grafana Alloy 等の他のエージェントでもよい。

## 9. 参考リンク

- 公式ドキュメント: https://grafana.com/docs/loki/latest/
- 関連: [grafana](./17-grafana.md) / [prometheus](./16-prometheus.md) / [tempo](./19-tempo.md) / [fluentd](./20-fluentd.md)
