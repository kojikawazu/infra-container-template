# 06. セキュリティ仕様書

認証・認可・暗号化・脆弱性対策を定義する。

> 本テンプレは**ローカル開発・検証用**。本番運用ではここに記載した「開発用の緩和」を必ず締め直すこと。

## ネットワーク公開範囲（最重要）

- **全サービスのホストポートは `127.0.0.1` バインド**（例: `127.0.0.1:5432:5432`）。
  - `localhost` からの接続性は変わらず、**同一LAN上の他端末からはアクセス不可**。
  - 開発機をカフェ・社内LAN等の共有ネットワークに繋いだ際の意図しない公開を防ぐ。
  - 外部からアクセスさせたい場合のみ、当該サービスのポートを明示的に `0.0.0.0` バインドへ変更する。
  - `scripts/validate-compose.sh` が全サービスの公開ポートを検査する（CI で PR ごとに実行）。`0.0.0.0` へ変更する場合は検査の期待値もあわせて見直し、理由を PR に書く。

## 認証

- 各ミドルウェアの認証情報は `.env`（`.env.example` をコピー）で集中管理。`.env` は Git 管理外。
- `.env.example` の値は**既知のダミー**（例: `admin`/`admin`）。loopback バインドで露出面を絞った上での開発用デフォルトであり、**LAN/公開環境で使う場合は必ず変更する**。

## 認可

- ローカル検証用のため、各サービスは管理者相当の単一アカウントのみを想定（ロール分離なし）。

## 暗号化・機密情報管理

- ローカル開発のため通信は基本 PLAINTEXT（TLS なし）。loopback バインドで通信経路をホスト内に閉じる。
- **OpenSearch**: 開発容易性のためセキュリティプラグインを無効化（HTTP・認証なし）。本番では TLS + 認証を必須化すること。
- **Kafka**: 開発用に PLAINTEXT リスナー。LAN へ公開する場合は SASL_PLAINTEXT 等で認証を付与する。
- **Prometheus の remote write 受信**: k6 の結果を受け取るため `--web.enable-remote-write-receiver` を有効化している。受信口（`/api/v1/write`）に認証は無く、到達できる者は任意のメトリクスを書き込める。loopback バインドで露出をホスト内に限定している。本番では受信口を無効化するか、認証付きリバースプロキシ（または Prometheus の `--web.config.file` による Basic 認証 + TLS）の背後に置く。
- **Fluentd の入力（forward 24224 / HTTP 9880）**: 開発用に認証・TLS なしで受け付ける。到達できる者は任意のログを Loki に投入できる。loopback バインドで露出を限定している。本番では forward に `<security>`（shared_key 認証）と `<transport tls>` を設定し、HTTP 入力は不要なら無効化する。
- シークレット・鍵ファイル・大容量バイナリはコミットしない。
- **秘匿ファイルの除外（`.gitignore`）**: `.env` / `.env.*`（`*.example` のテンプレートは追跡）と、鍵・認証情報 `*.key` / `*.pem` / `*.p12` / `*.pfx` / `*.jks` / `*.keystore` / `id_rsa` / `id_dsa` / `id_ecdsa` / `id_ed25519` / `credentials.json` / `serviceAccountKey.json` を除外する。
- **公開証明書・公開鍵との区別**: 公開証明書は `*.crt` / `*.cer`、公開鍵は `*.pub` で置けば追跡できる。`*.pem` は公開証明書と秘密鍵のどちらも入りうる形式のため、一律に除外する（公開証明書を PEM 形式で置きたい場合も拡張子を `.crt` にする）。拡張子が `.crt` でも中身に秘密鍵があれば、下記の gitleaks が検出する。
- **混入の検出（CI: `.github/workflows/secret-scan.yml`）**: `.gitignore` は追跡済みのファイル（`git add -f`・無視ルール追加前のコミット）に効かないため、検出側を CI に置く。PR と main への push で常に実行する（`paths` で絞らない）。
  - ファイル名: `scripts/check-secret-files.sh` が、追跡済み＋無視されていない未追跡のファイルを上記パターンで検査する。テンプレートと型定義（`*.example` / `*.sample` / `*.template` / `*.dist` / `*.env.d.ts`）は除く。
  - 内容: gitleaks（版と SHA-256 を固定）で全履歴を走査する。検出値は `--redact` でログに出さない。
  - `.gitignore` の除外範囲とファイル名検査の範囲は、`scripts/testdata/` の同じ一覧で両方を検証して揃える（`scripts/validate-gitignore.sh` / `scripts/test-check-secret-files.sh`）。
- **混入したときの対処**: Git の履歴は追記型で、一度 push した秘密は追跡を外しても履歴に残る。対処は履歴の書き換えではなく**鍵・トークンのローテーション**（失効と再発行）を先に行う。
- 導入時点（2026-12）で全履歴を走査し、秘匿ファイル・秘密の混入が 0 件であることを確認済み（ファイル名・gitleaks とも）。
- **initdb の実データ・秘密情報はコミットしない**。スキーマ・初期化スクリプト（`databases/*/initdb/*.sql` / `*.sh`）は再現性のため追跡するが、実データや認証情報を含む初期化は `*.local.*`（例: `900-seed.local.sql`）に置く。`*.local.*` と圧縮 dump（`*.gz` / `*.xz` / `*.zst` / `*.bz2`）・`*.dump` は `.gitignore` で除外し、`scripts/validate-gitignore.sh` で検証する（詳細は [05 データ仕様書](05-data-specification.md#初期化スクリプトinitdb)）。

## 脆弱性対策

- **LocalStack の `docker.sock` マウントは既定で無効**。マウントするとコンテナからホストの Docker を操作できる（実質ホスト権限＝コンテナエスケープ/ホストRCE 相当）ため、Lambda 実行が必要なときだけ opt-in する。
- **DynamoDB Local は `user: root`** で動作（named volume への書き込み権限確保のため）。privileged でもホストマウントでもなく、ポートは loopback のため影響は限定的。非 root 化するには volume の chown（init コンテナ等）が必要。
- **コンテナ権限の不変条件は自動で検証する**（`scripts/validate-compose.sh`、CI で PR ごとに実行）: `privileged: true`・ホストの名前空間（`network_mode` / `pid` / `ipc` = `host`）・`docker.sock` のマウント・書き込み可能な bind mount が無いこと、`user: root` が許可リスト（現在は dynamodb のみ）に限られること。opt-in で例外を入れる場合は、検査の許可リストとこの節を同じ PR で更新する。
- イメージはすべて完全なバージョンタグで固定する（再現性・既知脆弱性の回避）。`latest` だけでなく、`postgres:17`・`redis:7-alpine` のような一部指定のタグも使わない（新しい版が出るたびに中身が変わる）。版の番号体系が異なるものはその体系での完全な版で固定する（postgres は `17.12`、MSSQL は CU 番号付きの `2022-CU27-ubuntu-22.04`）。`scripts/validate-compose.sh` が解決済み設定（JSON）の `image` から可変・タグなし・一部指定のタグを検出する。
- **上流が開発を終了したイメージは置き換える**。固定タグでも配布元が消えると取得できなくなり、脆弱性修正も届かない。例: MinIO は上流 archive・公式イメージ取得不能かつ CVE-2025-62506（High）の修正版が入手できないため、RustFS（`rustfs/rustfs`、Apache-2.0、非 root 実行）に置き換えた。
