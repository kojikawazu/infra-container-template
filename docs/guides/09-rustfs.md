# RustFS (S3互換オブジェクトストレージ) 学習ガイド

> 一覧に戻る → [docs/guides/00-index.md](./00-index.md)

## 1. 概要

| 項目 | 値 |
|------|----|
| イメージ | `rustfs/rustfs:1.0.7` |
| コンテナ名 | `infra-rustfs` |
| カテゴリ | オブジェクトストレージ（S3 互換） |
| profile | `rustfs` / `storage` / `all` |
| ホストポート | API `9000` / コンソール `9001`（`127.0.0.1` バインド） |
| Web クライアント | RustFS 内蔵コンソール（http://localhost:9001/rustfs/console/） |

RustFS は Amazon S3 互換 API を持つ OSS（Apache-2.0）のオブジェクトストレージ。Rust 製で、画像・動画・バックアップ・ログなどの非構造化データを「バケット」に保存する。S3 SDK のコードをそのまま使える。

> 以前は MinIO を同梱していたが、上流リポジトリが archive され公式イメージが取得できなくなったため RustFS に置き換えた（MinIO からの移行は「8. つまずきポイント」参照）。

## 2. 目的・ユースケース

- S3 を使うアプリのローカル開発（AWS 課金なし）
- ファイルアップロード機能の検証（画像・添付ファイル）
- S3 SDK / 署名付き URL の学習

## 3. 起動方法

```bash
docker compose --profile rustfs up -d        # RustFS のみ（storage profile も同じ構成）
make up p=storage
docker compose -f storage/rustfs/compose.yaml up rustfs   # 単独
```

- 関連クライアント: **内蔵コンソール** → http://localhost:9001/rustfs/console/（`RUSTFS_ACCESS_KEY` / `RUSTFS_SECRET_KEY` でログイン）。ここでバケット作成・ファイル閲覧ができる。
- 起動確認: `curl http://localhost:9000/health/ready` が `200` を返せば受付可能（healthcheck も同じエンドポイントを使う）。

## 4. 接続情報

| 接続元 | エンドポイント（API） |
|--------|----------------------|
| ホスト PC | `http://localhost:9000` |
| コンテナ間 | `http://rustfs:9000` |

| `.env` キー | 既定値 | 用途 |
|-------------|--------|------|
| `RUSTFS_ACCESS_KEY` | `rustfsadmin` | アクセスキー（管理者） |
| `RUSTFS_SECRET_KEY` | `rustfspass` | シークレットキー |
| `RUSTFS_API_PORT` | `9000` | S3 API ポート |
| `RUSTFS_CONSOLE_PORT` | `9001` | Web コンソールポート |

- データは `infra-rustfs-data` に永続化。
- ⚠ S3 SDK では **`forcePathStyle`（パス形式）と `endpoint` の指定が必須**。RustFS は既定でパス形式のみ対応（仮想ホスト形式は `RUSTFS_SERVER_DOMAINS` の設定が必要）。
- コンテナは非 root（uid 10001）で動作する。

## 5. 使用例（CLI）

コンテナに同梱の CLI `rc`（MinIO の `mc` に相当）で操作できる。接続先は環境変数 `RC_HOST_<別名>` で渡す:

```bash
docker exec -it infra-rustfs sh -c '
  export RC_HOST_local=http://rustfsadmin:rustfspass@localhost:9000
  echo hello > /tmp/hello.txt
  rc bucket create local/my-bucket
  rc cp /tmp/hello.txt local/my-bucket/hello.txt
  rc ls local/my-bucket
'
```

ホスト PC の AWS CLI からも使える（認証は `RUSTFS_ACCESS_KEY` / `RUSTFS_SECRET_KEY`）:

```bash
export AWS_ACCESS_KEY_ID=rustfsadmin AWS_SECRET_ACCESS_KEY=rustfspass AWS_DEFAULT_REGION=us-east-1
aws --endpoint-url http://localhost:9000 s3 mb s3://my-bucket
echo "hello" > hello.txt
aws --endpoint-url http://localhost:9000 s3 cp hello.txt s3://my-bucket/
aws --endpoint-url http://localhost:9000 s3 ls s3://my-bucket/
```

## 6. アプリへの実装（TypeScript / Node.js）

```bash
npm install @aws-sdk/client-s3
```

```ts
import { S3Client, CreateBucketCommand, PutObjectCommand, ListObjectsV2Command } from "@aws-sdk/client-s3";

const s3 = new S3Client({
  endpoint: process.env.S3_ENDPOINT ?? "http://localhost:9000", // コンテナ間は http://rustfs:9000
  region: "us-east-1",
  credentials: { accessKeyId: "rustfsadmin", secretAccessKey: "rustfspass" },
  forcePathStyle: true, // RustFS では必須
});

await s3.send(new CreateBucketCommand({ Bucket: "my-bucket" }));
await s3.send(new PutObjectCommand({ Bucket: "my-bucket", Key: "hello.txt", Body: "hello" }));
const list = await s3.send(new ListObjectsV2Command({ Bucket: "my-bucket" }));
console.log(list.Contents);
```

## 7. アプリへの実装（Python）

```bash
pip install boto3
```

```python
import boto3
from botocore.config import Config

s3 = boto3.client(
    "s3",
    endpoint_url="http://localhost:9000",   # コンテナ間は http://rustfs:9000
    aws_access_key_id="rustfsadmin", aws_secret_access_key="rustfspass",
    region_name="us-east-1",
    config=Config(s3={"addressing_style": "path"}),  # パス形式を明示
)
s3.create_bucket(Bucket="my-bucket")
s3.put_object(Bucket="my-bucket", Key="hello.txt", Body=b"hello")
print([o["Key"] for o in s3.list_objects_v2(Bucket="my-bucket").get("Contents", [])])
```

## 8. つまずきポイント・Tips

- **`forcePathStyle: true` を忘れると失敗**: 最頻出ミス。既定ではパス形式（`endpoint/bucket/key`）のみ対応。
- **`endpoint` の指定必須**: 指定しないと実 AWS S3 に繋がる。
- **コンソールの URL は `/rustfs/console/`**: http://localhost:9001/ を開くと `AccessDenied`（403）になる。
- **API 9000 と コンソール 9001 は別物**: SDK は 9000、ブラウザで覗くのは 9001。
- **`localhost` と `rustfs` の取り違え**: ホストのアプリは `http://localhost:9000`、コンテナ内は `http://rustfs:9000`。
- **ログは `docker logs infra-rustfs`**: RustFS は既定でコンテナ内のファイルにログを書くが、本テンプレは `RUSTFS_OBS_LOG_DIRECTORY: ""` で標準出力に切り替えている。
- **MinIO からの移行**（以前のテンプレを使っていた場合）:

  | 項目 | MinIO（旧） | RustFS（新） |
  |------|-------------|--------------|
  | ホスト名（コンテナ間） | `minio:9000` | `rustfs:9000` |
  | profile | `minio` | `rustfs`（`storage` / `all` は同じ） |
  | `.env` | `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` / `MINIO_API_PORT` / `MINIO_CONSOLE_PORT` | `RUSTFS_ACCESS_KEY` / `RUSTFS_SECRET_KEY` / `RUSTFS_API_PORT` / `RUSTFS_CONSOLE_PORT` |
  | コンソール | http://localhost:9001 | http://localhost:9001/rustfs/console/ |
  | CLI | `mc` | `rc` |
  | ボリューム | `infra-minio-data` | `infra-rustfs-data`（データは引き継がない） |

  旧ボリュームが不要なら `docker volume rm infra-minio-data` で削除する（データは消える）。必要なデータは移行前に `mc mirror` や AWS CLI の `s3 sync` で退避してから、RustFS へ入れ直す。

## 9. 参考リンク

- 公式ドキュメント: https://docs.rustfs.com/
- リポジトリ: https://github.com/rustfs/rustfs
- 関連: [localstack ガイド](./15-localstack.md)（S3 含む AWS エミュレータ）
