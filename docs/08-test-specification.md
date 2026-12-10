# 08. テスト仕様書

テスト戦略・テストケース・カバレッジ目標・ツールを定義する。

## テスト戦略

本テンプレはアプリコードを持たないインフラ定義集のため、**「テスト」= compose 構成と `.gitignore` の妥当性検証**と位置づける。
`docker compose config` による静的検証で、Docker デーモンを起動せずに「定義が正しくマージ・解決でき、各 profile が意図通りにサービスを選択できる」ことを証明する。実行: `./scripts/validate-compose.sh`。
あわせて `git check-ignore` による `.gitignore` の検証で、「追跡すべきファイルが無視されず、コミットしてはならないファイルが無視される」ことを証明する。実行: `./scripts/validate-gitignore.sh`。

## テストケース

### compose 構成の検証（`scripts/validate-compose.sh`）

`scripts/validate-compose.sh` が以下を検証する（詳細な分類は docs/test-design/ 追加時に整理）。

| 分類 | ケース |
|------|--------|
| 正常系 | 全 compose が `--profile all` でマージ・解決できる |
| 正常系 | 公開している全 profile（グループ・サービス固有・`k6`）が、期待するサービスを**名前の完全一致**で選択する（件数だけでは別サービスへの入れ替わりを検出できない。例: `sql` = adminer, mariadb, mssql, mysql, postgres / `kafka` = kafka, kafka-ui / `rabbitmq` = rabbitmq）。スクリプトの期待値表 `EXPECTED_PROFILES` を README・ガイドの起動説明の正本とする |
| 準正常系 | ワンショットの k6 は `all` / `monitoring` に含まれない（まとめ起動で意図しない負荷試験が走らないことの証明） |
| 準正常系 | profile 未指定では 0 サービス（意図的な選択を強制する仕様の証明） |
| 異常系 | 未知の profile を指定しても 0 サービス（安全に空集合を返す） |
| 異常系 | compose が定義する profile の集合が `EXPECTED_PROFILES` と一致する（期待サービスを定めない profile の追加を検出する） |
| 異常系 | 前提: jq があり、解決済みの設定（`--profile all --profile k6 config --format json`）を取得できる。取得できなければ以降の検査は `no-json` で FAIL し、「違反 0 件」と取り違えない |
| 異常系 | 可変タグ（`latest` 等）・タグなしのイメージが混入していない（JSON の `.services[].image` で判定。digest 固定 `@sha256:` は可） |
| 正常系 | MongoDB のイメージが `mongo:8.0.<パッチ>` の完全なバージョンで固定されている |
| 異常系 | **全サービス**の公開ポートがすべて `127.0.0.1` バインド（公開ポートが 1 件以上あることも確認）、k6 はホストポートを公開しない |
| 異常系 | `privileged: true` が無い |
| 異常系 | ホストの名前空間（`network_mode` / `pid` / `ipc` が `host`）を使わない |
| 異常系 | `docker.sock` をマウントしていない（LocalStack は opt-in でコメントアウト） |
| 異常系 | bind mount（ホストパス）がすべて `read_only` |
| 異常系 | `user: root` / `0` は許可リスト（dynamodb。理由は 06 セキュリティ仕様書）のサービスだけ |
| 異常系 | compose が参照する `${VAR}` がすべて `.env.example` にある（任意の変数は `# VAR=` のコメントでよい） |
| 異常系 | `.env.example` のキーがすべて compose から参照されている（使われなくなった変数を残さない。Compose 自身が読む `COMPOSE_*` は除く） |
| 異常系 | compose ファイルに中括弧なしの `$VAR` 参照が無い（上の照合をすり抜けるため。`$$VAR` のエスケープは除く） |
| 異常系 | 取得不能になった `minio/minio` イメージが残っていない（1 つでも残ると `--profile all` が起動できない） |
| 異常系 | 一部指定のタグ（`postgres:17` / `redis:7-alpine` / `mongo:8` 等）が 1 つも無い（JSON の `.services[].image` で判定）。タグに `X.Y.Z` の完全なバージョンを含むことを求め、例外は版の番号体系が異なる postgres（`MAJOR.MINOR` が完全な版: `17.12`）と MSSQL の CU 番号付きタグ（`2022-CU27-ubuntu-22.04`）のみ |
| 異常系 | Prometheus の remote write 受信口が有効（無効だと k6 の結果が黙って欠落する） |
| 異常系 | Tempo の OTLP 受信口（gRPC 4317 / HTTP 4318）が `0.0.0.0` で待ち受ける（Tempo 2.10 は既定が `127.0.0.1` で、明示を消すと他コンテナからのトレースが黙って届かない） |
| 異常系 | Loki のボリューム（`loki-data`）が実際の保存先 `/loki`（イメージ同梱設定の `path_prefix`）にマウントされている（外すとコンテナ再作成でログが消える） |
| 異常系 | distroless の Loki / Tempo にシェル前提（`CMD-SHELL` / `wget`）の healthcheck が無い（置くと正常でも永久に unhealthy になる） |
| 異常系 | 同一メジャー内で更新したイメージ（#25）が更新前のタグに戻っていない |

### `.gitignore` の検証（`scripts/validate-gitignore.sh`）

`git check-ignore --no-index` でパターンだけを判定する（ファイルが存在しなくてよい）。

| 分類 | ケース |
|------|--------|
| 正常系 | 4 DB（postgres / mysql / mariadb / pgvector）の `initdb/001-schema.sql` / `002-seed.sh` が無視されない（初期化の再現性） |
| 正常系 | テンプレ提供の `pgvector/initdb/01-enable-vector.sql` が無視されない |
| 準正常系 | 4 DB の手元専用 `initdb/*.local.sql` / `*.local.sh` が無視される |
| 準正常系 | 4 DB の実データ dump（`*.sql.gz` / `*.sql.xz` / `*.sql.zst` / `*.sql.bz2` / `*.dump`）が無視される |
| 準正常系 | 鍵・認証情報・`.env` の代表パス（`scripts/testdata/secret-files.txt`）が無視される |
| 正常系 | 公開証明書（`*.crt` / `*.cer`）・公開鍵（`*.pub`）・テンプレート（`*.example`）・紛らわしい名前のコード（`scripts/testdata/non-secret-files.txt`）が無視されない |
| 異常系 | 追跡済みのファイルが無視ルールに一致していない（`git ls-files -ci --exclude-standard` が空。一致はルールの書き過ぎか誤コミット） |
| 異常系 | 共有フィクスチャ（`scripts/testdata/*.txt`）が 1 件以上ある（消える・空になると検査 0 件のまま PASS するため） |
| 異常系 | Git リポジトリの外など判定に失敗した場合に、「無視されない」と取り違えず失敗として扱う |

### 秘匿ファイル検査の検証（`scripts/test-check-secret-files.sh`）

`scripts/check-secret-files.sh` を、一時的な Git リポジトリに対して実行して終了コードと出力を確かめる。

| 分類 | ケース |
|------|--------|
| 正常系 | 秘匿ファイルが無いリポジトリでは終了コード 0 |
| 正常系 | 公開証明書・公開鍵・テンプレート・型定義（`*.env.d.ts`）・`.env.sample` / `.template` / `.dist` を検出しない |
| 正常系 | このリポジトリの追跡済み・未追跡ファイルに秘匿ファイルが無い |
| 準正常系 | `.gitignore` で無視されている未追跡の秘匿ファイル（手元の `.env` や鍵）は検出しない |
| 異常系 | 無視されていない秘匿ファイルを、`scripts/testdata/secret-files.txt` の 1 件ずつについて終了コード 1 で検出し、パスを表示する（`.gitignore` と同じ一覧で範囲の一致を保証） |
| 異常系 | `git add -f` で追跡された鍵・`.env` を検出する（`.gitignore` は追跡済みに効かない） |
| 異常系 | Git リポジトリの外では終了コード 2 で失敗する（判定できないのに通さない） |
| 異常系 | 共有フィクスチャが 1 件以上ある |

> 内容の検査（gitleaks）は CI（`.github/workflows/secret-scan.yml`）で全履歴に対して実行する。導入時にローカルで全履歴・作業ツリーを走査して 0 件であること、偽の AWS キーと秘密鍵を入れた一時リポジトリでは検出（終了コード 1）されることを確認した。

> 比率の目安（正常系1 : 異常系2）は業務ロジック向けの指針。構成検証では意味のある異常系が限られるため、network/volume の存在確認など正常系が主となる。

> 実行時の疎通（Fluentd → Loki へのログ到達、k6 → Prometheus への remote write 到達）は Docker デーモンが必要なため本スクリプトの対象外。手順は各ガイド（[20 Fluentd](guides/20-fluentd.md) / [21 k6](guides/21-k6.md)）の「使用例」で確認する。

### 学習ガイドの主要な実行例（smoke test・手動）

ガイドの「使用例」「アプリへの実装」を変更したら、該当する行を実際のコンテナで確かめる（Docker デーモンが必要なため CI では実行しない）。前提: `.env` が無くても compose の既定値で起動する。ホストの AWS CLI の例は `~/.aws` に依存しないことを確かめるため、`AWS_CONFIG_FILE=/nonexistent AWS_SHARED_CREDENTIALS_FILE=/nonexistent` の環境でも実行する。

| ガイド | 起動 | 実行する例 | 期待する結果 |
|------|------|-----------|-------------|
| [04 MSSQL](guides/04-mssql.md) | `docker compose --profile mssql up -d mssql` | 「アプリへの実装」の `IF OBJECT_ID(...) IS NULL CREATE TABLE` を `sqlcmd -d appdb` で 2 回実行し、INSERT / SELECT | 2 回ともエラーにならない（冪等）。SELECT で行が返る。`CREATE TABLE IF NOT EXISTS` は `Msg 156` になる（T-SQL に無い構文） |
| [07 DynamoDB](guides/07-dynamodb.md) | `docker compose --profile dynamodb up -d dynamodb` | 「使用例」の `export AWS_...` → create-table / put-item / scan | scan の Count が 1。`export` なしでは `NoRegion` で失敗する |
| [09 RustFS](guides/09-rustfs.md) | `docker compose --profile rustfs up -d` | 「ホスト PC の AWS CLI」の `export AWS_...` → `s3 mb` / `cp` / `ls` | `ls` にアップロードしたファイルが出る |
| [15 LocalStack](guides/15-localstack.md) | `docker compose --profile localstack up -d` | 「使用例」の `export AWS_...` → `s3 mb` / `s3 ls` / `sqs create-queue` | バケットとキュー URL が返る。`export` なしでは `NoCredentials` で失敗する |
| [16 Prometheus](guides/16-prometheus.md) | （アプリ側のみ） | 空のディレクトリで `npm install express prom-client` → ガイドのコードを実行し `curl localhost:8080/metrics` | `app_requests_total` が出る |
| [18 Loki](guides/18-loki.md) | `docker compose --profile loki up -d` | `curl /ready` が `ready` になってから「使用例」の push → query_range | push が HTTP 204、query で `hello loki` が返る。タイムスタンプ末尾が `N`（古い macOS の `date +%s%N`）だと HTTP 400 |
| [17 Grafana](guides/17-grafana.md) | `docker compose --profile logging up -d` | 18 Loki の push 後、Explore（または `/api/ds/query`）で `{app="demo"}` | 1 件以上ヒットする |
| [19 Tempo](guides/19-tempo.md) | `docker compose --profile tempo up -d` | OTLP/HTTP（`:4318/v1/traces`）でスパンを 1 件送り、`/api/traces/<TraceID>` で取得 | 送ったスパンが返る（サービスグラフは metrics-generator 未構成のため対象外） |

> 導入時（#19）に上記をすべて実行し、期待どおりであることを確認した（macOS 27 / Docker 29.1.3 / AWS CLI 2.37.10）。片付けは `docker compose --profile all down`（ボリュームは残る。消すなら `down -v`）。

## カバレッジ目標

- ルート `compose.yaml` が `include` する全 compose ファイルが `config` で解決できること（100%）。
- 公開している全 profile が、期待するサービス集合（名前の完全一致）を解決できること。

## テストツール / 実行環境

- Docker Compose v2.20+（`config --services` / `config --format json`）。Bash スクリプト。Docker デーモン不要。
- jq。`validate-compose.sh` が解決済み設定（JSON）の判定に使う（無ければ FAIL）。
- Git（`check-ignore --no-index`）。`.gitignore` の検証に使う。
- CI: `.github/workflows/validate.yml` が PR・main への push で `validate-compose.sh` / `validate-gitignore.sh` / `test-check-secret-files.sh` を常に実行する（終了コードで合否判定。`paths` で絞らない）。
- 秘匿情報の混入検出は `.github/workflows/secret-scan.yml` が PR・main への push で常に実行する（`scripts/check-secret-files.sh` + gitleaks）。
