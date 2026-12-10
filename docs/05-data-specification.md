# 05. データ仕様書

データモデル・スキーマ・データフローを定義する。

## データモデル / ER 図

<!-- エンティティと関連を記述する（ER 図を添付してもよい） -->

## DB スキーマ

<!-- テーブル定義（カラム・型・制約・インデックス）を記述する -->

## データフロー

<!-- データの入力・変換・保存・出力の流れを記述する -->

## データ保持・移行

<!-- 保持期間・アーカイブ・マイグレーション方針を記述する -->

### 初期化スクリプト（initdb）

- PostgreSQL / MySQL / MariaDB / pgvector は `databases/<DB>/initdb/` を `/docker-entrypoint-initdb.d`（読み取り専用）にマウントし、直下の `*.sql` / `*.sh` を**データボリュームが空のときだけ**ファイル名順に実行する。既存ボリュームに対しては再実行されないため、スキーマ変更はボリュームの再作成（`down -v`）かマイグレーションで行う。
- **スキーマ・初期化スクリプトは Git で追跡する**（初期化の再現性）。4 DB で同じ方針。
- **実データ・秘密情報はコミットしない**。`.gitignore` が `databases/*/initdb/` の次のファイルを除外する:
  - `*.local.*`（手元専用。例: `900-seed.local.sql`）。entrypoint は直下しか実行しないため、サブディレクトリではなく接尾辞で区別する
  - 圧縮 dump `*.gz` / `*.xz` / `*.zst` / `*.bz2` と pg_dump のカスタム形式 `*.dump`
- 拡張子が `.sql` のままの平文の実データ dump は自動では除外できない。実データを含むなら `.local.` を付ける。
- この方針は `scripts/validate-gitignore.sh` が `git check-ignore` で検証する。

## ベクトルデータ (pgvector)

- 通常の業務 RDB（`postgres`）とは**別コンテナ** `pgvector`（ポート 5433・ボリューム `infra-pgvector-data`）で扱う。資源・責務を業務DBと分離するため。
- イメージ `pgvector/pgvector:0.8.7-pg17` は公式 postgres の上位互換。初回起動時に `databases/pgvector/initdb/01-enable-vector.sql` が `CREATE EXTENSION vector` を実行する。
- ベクトル型 `vector(N)` と近傍検索演算子（`<->` L2 / `<=>` コサイン / `<#>` 内積）を利用できる。RAG・類似検索用途を想定。
