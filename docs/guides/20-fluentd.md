# Fluentd (ログ収集・転送) 学習ガイド

> 一覧に戻る → [docs/guides/00-index.md](./00-index.md)

## 1. 概要

| 項目 | 値 |
|------|----|
| イメージ | `infra-fluentd:v1.20.1-loki1.3.0`（`fluent/fluentd:v1.20.1-debian-1.3` + `fluent-plugin-grafana-loki` 1.3.0 をローカルビルド） |
| コンテナ名 | `infra-fluentd` |
| カテゴリ | 監視（ログ収集・転送） |
| profile | `fluentd` / `logging` / `monitoring` / `all` |
| ホストポート | `24224`（forward・TCP/UDP）/ `9880`（HTTP）（`127.0.0.1` バインド） |
| Web クライアント | なし（送ったログは [Grafana](./17-grafana.md) → [Loki](./18-loki.md) で参照） |

Fluentd は「ログの配管」を担うデータコレクタ。さまざまな入力（アプリのロガー・Docker・HTTP）からログを受け取り、加工して、任意の出力先へ転送する。本テンプレでは受け取ったログを**すべて [Loki](./18-loki.md) に送る**構成にしてあり、Grafana の Explore で `{job="fluentd"}` として閲覧できる。

```
アプリ / Docker ログドライバ / curl
        │  forward :24224 ・ HTTP :9880
        ▼
     Fluentd ──(push)──► Loki :3100 ──► Grafana :3000 (Explore)
```

## 2. 目的・ユースケース

- アプリがログ送信先（Loki など）を直接知らなくて済むよう、**収集と保存を分離**する
- Docker の `fluentd` ログドライバで、**コンテナの標準出力をまとめて集約**する
- タグによる振り分け・レコード加工（項目の追加・削除）の練習
- 出力先を差し替える（Loki → OpenSearch / S3 等）だけで保存先を変えられる構成の体験

## 3. 起動方法

```bash
docker compose --profile logging up -d       # Fluentd + Loki + Grafana（ログ経路だけ）
docker compose --profile fluentd up -d       # Fluentd 単体（Loki が無いとバッファに溜めて再送を繰り返す）
make up p=logging
docker compose -f monitoring/fluentd/compose.yaml up fluentd   # 単独
```

- **初回はイメージのビルドが走る**（`monitoring/fluentd/Dockerfile`。数十秒）。Dockerfile を変えたら `docker compose --profile fluentd build` で作り直す。
- 起動確認: `docker compose --profile logging ps` で `infra-fluentd` が `healthy` になれば受付可能。

## 4. 接続情報

| 接続元 | forward（ロガー / Docker） | HTTP（curl） |
|--------|---------------------------|--------------|
| ホスト PC | `localhost:24224` | `http://localhost:9880/<タグ>` |
| コンテナ間 | `fluentd:24224` | `http://fluentd:9880/<タグ>` |
| Docker ログドライバ | `localhost:24224`（⚠ 下記 Tips 参照） | — |

| `.env` キー | 既定値 | 用途 |
|-------------|--------|------|
| `FLUENTD_FORWARD_PORT` | `24224` | forward プロトコル（TCP/UDP） |
| `FLUENTD_HTTP_PORT` | `9880` | HTTP 入力 |

- 設定は `monitoring/fluentd/fluent.conf`（読み取り専用マウント）。変更後は `docker compose --profile fluentd restart fluentd`。
- Loki に付くラベル: `job="fluentd"`（固定）と `fluentd_tag="<タグ>"`。本文は JSON で保存される。
- バッファはメモリのみでボリュームは持たない（再起動で未送信分は消える）。

## 5. 使用例（curl → Loki で確認）

```bash
# 1) HTTP 入力にログを 1 件送る（URL パスの demo.app がタグになる）
curl -X POST -H 'Content-Type: application/json' \
  -d '{"level":"info","message":"hello fluentd"}' \
  http://localhost:9880/demo.app

# 2) 数秒後（flush_interval 2s）、Loki に届いたか確認する
curl -G http://localhost:3100/loki/api/v1/query_range \
  --data-urlencode 'query={job="fluentd", fluentd_tag="demo.app"}'
```

Grafana（http://localhost:3000）→ Explore → データソース `Loki` で次の LogQL を実行する:

```logql
{job="fluentd", fluentd_tag="demo.app"} | json | level="info"
```

### Docker コンテナのログを丸ごと集める（ログドライバ）

自分のアプリの compose に `logging` を書くと、そのコンテナの標準出力が Fluentd 経由で Loki に入る:

```yaml
services:
  my-app:
    image: my-app:1.0.0
    logging:
      driver: fluentd
      options:
        fluentd-address: localhost:24224   # ⚠ fluentd:24224 ではない（Tips 参照）
        fluentd-async: "true"              # Fluentd 未起動でもアプリを起動できるようにする
        tag: docker.my-app                 # → Loki の fluentd_tag ラベルになる
```

Docker ログドライバのレコードは `log`（本文）/ `container_name` / `source`（stdout/stderr）などを持つ。LogQL 例: `{fluentd_tag="docker.my-app"} | json | source="stderr"`。

## 6. アプリへの実装（TypeScript / Node.js）

forward プロトコルのロガーで送る（HTTP より軽量で、送信側でもバッファ・再送する）。

```bash
npm install @fluent-org/logger
```

```ts
import { FluentClient } from "@fluent-org/logger";

const logger = new FluentClient("demo", {          // タグの接頭辞
  socket: {
    host: process.env.FLUENTD_HOST ?? "localhost",  // コンテナ間は "fluentd"
    port: 24224,
  },
});

await logger.emit("app", { level: "info", message: "hello fluentd" }); // タグ demo.app
await logger.disconnect();
// Grafana の Explore で {fluentd_tag="demo.app"}
```

## 7. アプリへの実装（Python）

```bash
pip install fluent-logger
```

```python
import os
from fluent import sender

logger = sender.FluentSender(
    "demo",                                    # タグの接頭辞
    host=os.getenv("FLUENTD_HOST", "localhost"),  # コンテナ間は "fluentd"
    port=24224,
)
if not logger.emit("app", {"level": "error", "message": "hello fluentd"}):  # タグ demo.app
    print(logger.last_error)
logger.close()
# Grafana の Explore で {fluentd_tag="demo.app"} | json | level="error"
```

## 8. つまずきポイント・Tips

- **ログドライバの接続先は `localhost:24224`**: `logging.driver: fluentd` で送信するのはコンテナではなく **Docker デーモン（ホスト側）** のため、サービス名 `fluentd` は解決できない。ホストに公開した `localhost:24224` を指定する（他のアプリ実装と逆なので要注意）。
- **`fluentd-async` を付けないとアプリが起動しない**: 既定では起動時に Fluentd へ接続できないとコンテナの起動自体が失敗する。開発では `fluentd-async: "true"` を付ける。
- **ログドライバ使用中は `docker logs` が使えない場合がある**: Docker Desktop / Engine 20.10 以降は「デュアルロギング」で読めるが、無効化されている環境では Grafana 側で見る。
- **Loki のラベルを増やしすぎない**: `fluent.conf` の `<label>` に `container_id` やリクエスト ID のような値の種類が多いキーを入れると、Loki のストリーム数が爆発する。絞り込みは `| json` の後で行う（[18 Loki](./18-loki.md)）。
- **送ったのに出てこない**: ① `docker logs infra-fluentd` に `failed to flush the buffer` が出ていないか（Loki 未起動）② Grafana の時間範囲 ③ ラベル名（`fluentd_tag`）を確認する。
- **プラグインを追加したい**: `monitoring/fluentd/Dockerfile` の `fluent-gem install` に追記して再ビルドする。バージョン（`-v`）は必ず固定する。
- **Fluent Bit との違い**: Fluent Bit は C 製の軽量版でエージェント用途向き、Fluentd は Ruby 製でプラグインが豊富な集約向き。Loki 公式の Grafana Alloy も同じ役割を担える。

## 9. 参考リンク

- 公式ドキュメント: https://docs.fluentd.org/
- Loki 出力プラグイン: https://grafana.com/docs/loki/latest/send-data/fluentd/
- Docker fluentd ログドライバ: https://docs.docker.com/engine/logging/drivers/fluentd/
- 関連: [loki](./18-loki.md) / [grafana](./17-grafana.md) / [k6](./21-k6.md)
