#!/usr/bin/env bash
# compose 構成の検証テスト（Docker デーモン不要・`docker compose config` のみで完結）。
# インフラテンプレの「テスト」= 構成定義が正しくマージ・解決でき、各 profile が意図通りに
# サービスを選択できることの証明。CI でもローカルでも実行可能。
#
#   使い方: ./scripts/validate-compose.sh
set -uo pipefail
cd "$(dirname "$0")/.."

pass=0
fail=0
check() { # check <説明> <expected> <actual>
  if [ "$2" = "$3" ]; then
    printf "  \033[32mPASS\033[0m %s (=%s)\n" "$1" "$3"; pass=$((pass + 1))
  else
    printf "  \033[31mFAIL\033[0m %s (expected=%s actual=%s)\n" "$1" "$2" "$3"; fail=$((fail + 1))
  fi
}
svc_count() { docker compose --profile "$1" config --services 2>/dev/null | sed '/^$/d' | wc -l | tr -d ' '; }
# 選択されたサービス名をソートしてカンマ区切りで返す。件数だけの照合では、別のサービスに
# 入れ替わっても件数が同じなら検出できず、説明との突き合わせにも使えない（#15）。
svc_names() { docker compose --profile "$1" config --services 2>/dev/null | sed '/^$/d' | LC_ALL=C sort | paste -sd, -; }
# 出力を変数に受けてから照合する。`docker compose ... | grep -q` だと grep が一致時点で読み取りを
# やめ、pipefail 下で docker compose の SIGPIPE がパイプライン失敗となり「含まれる」を no と誤判定する。
has_svc() {
  local svcs
  svcs="$(docker compose --profile "$1" config --services 2>/dev/null)"
  grep -qx "$2" <<<"$svcs" && echo yes || echo no
}

echo "== 正常系: 全 compose がマージ・解決できる =="
if docker compose --profile all config >/dev/null 2>&1; then
  printf "  \033[32mPASS\033[0m docker compose --profile all config\n"; pass=$((pass + 1))
else
  printf "  \033[31mFAIL\033[0m docker compose --profile all config\n"; fail=$((fail + 1))
fi

echo "== 正常系: 各 profile が期待どおりのサービス（名前の完全一致）を選択する =="
# README・ガイドの起動説明の正本。サービス固有の profile とグループの profile は同じ集合とは限らない
# （例: kafka = kafka + kafka-ui、messaging はさらに rabbitmq）。説明を変えるときはここと揃える。
# 書式: <profile>=<サービス名をソートしてカンマ区切り>
EXPECTED_PROFILES=(
  "all=adminer,bigquery,dynamodb,dynamodb-admin,fluentd,grafana,kafka,kafka-ui,localstack,loki,mailpit,mariadb,mongo-express,mongodb,mssql,mysql,opensearch,opensearch-dashboards,pgvector,postgres,prometheus,rabbitmq,redis,redisinsight,rustfs,tempo"
  # グループ profile
  "sql=adminer,mariadb,mssql,mysql,postgres"
  "nosql=dynamodb,dynamodb-admin,mongo-express,mongodb"
  "messaging=kafka,kafka-ui,rabbitmq"
  "emulator=bigquery,localstack"
  "monitoring=fluentd,grafana,loki,prometheus,tempo"
  "logging=fluentd,grafana,loki"
  "search=opensearch,opensearch-dashboards"
  "storage=rustfs"
  "vector=pgvector"
  # サービス固有 profile
  "postgres=adminer,postgres"
  "mysql=adminer,mysql"
  "mariadb=adminer,mariadb"
  "mssql=adminer,mssql"
  "pgvector=pgvector"
  "mongodb=mongo-express,mongodb"
  "dynamodb=dynamodb,dynamodb-admin"
  "redis=redis,redisinsight"
  "rustfs=rustfs"
  "kafka=kafka,kafka-ui"
  "rabbitmq=rabbitmq"
  "mailpit=mailpit"
  "opensearch=opensearch,opensearch-dashboards"
  "bigquery=bigquery"
  "localstack=localstack"
  "prometheus=prometheus"
  "grafana=grafana"
  "loki=loki"
  "tempo=tempo"
  "fluentd=fluentd"
  "k6=k6"
)
for entry in "${EXPECTED_PROFILES[@]}"; do
  check "profile=${entry%%=*}" "${entry#*=}" "$(svc_names "${entry%%=*}")"
done

echo "== 準正常系: profile 未指定では何も起動しない（意図的な選択を強制）=="
check "no profile -> 0 services" 0 "$(docker compose config --services 2>/dev/null | sed '/^$/d' | wc -l | tr -d ' ')"

echo "== 準正常系: ワンショットの k6 はまとめ起動に含まれない（意図しない負荷試験を防ぐ）=="
check "k6 not in all"        no "$(has_svc all k6)"
check "k6 not in monitoring" no "$(has_svc monitoring k6)"

echo "== 異常系: 未知の profile は 0 サービス（安全に空集合）=="
check "unknown profile -> 0 services" 0 "$(svc_count no-such-profile)"

echo "== 異常系: 期待サービスを定めていない profile が増えていない（#15）=="
# compose に profile を足したのに上の期待値表へ載せないと、その起動説明は検証されないまま残る。
expected_profile_names="$(printf '%s\n' "${EXPECTED_PROFILES[@]}" | cut -d= -f1 | LC_ALL=C sort | paste -sd, -)"
actual_profile_names="$(docker compose config --profiles 2>/dev/null | sed '/^$/d' | LC_ALL=C sort | paste -sd, -)"
check "defined profiles == expected profiles" "$expected_profile_names" "$actual_profile_names"

echo "== 異常系: 可変タグのイメージが混入していない（再現性の担保）=="
# `latest` 等の可変タグは中身が黙って変わり、再現性を壊す（.claude/rules/security.md）。
# `docker compose config` の解決結果を見るため、include 先の記述漏れも検出できる。
check "mutable image tags" 0 \
  "$(docker compose --profile all config 2>/dev/null | grep -E '^\s+image:.*:(latest|[0-9]{4}-latest)$' | wc -l | tr -d ' ')"
check "untagged images" 0 \
  "$(docker compose --profile all config 2>/dev/null | grep -E '^\s+image:\s*[^:]+$' | wc -l | tr -d ' ')"

echo "== 異常系: 一部指定のタグが混入していない（#26）=="
# postgres:17 / redis:7-alpine のような一部指定は、新しい版が出るたびに中身が変わる
# （実例: pgvector:pg17 が 2026-12-08 に 0.8.x から 1.0.0 へ切り替わった）。
# タグに X.Y.Z の完全なバージョンを含むことを求める。版の番号体系が異なる 2 つだけを例外とする:
#   - postgres: v10 以降は MAJOR.MINOR が完全な版（17.12）
#   - MSSQL: CU 番号付きタグ（2022-CU27-ubuntu-22.04）
partial_images="$(docker compose --profile all config 2>/dev/null | grep -E '^\s+image:' \
  | grep -vE ':[^:]*[0-9]+\.[0-9]+\.[0-9]+[^:]*$' \
  | grep -vE '^\s+image:\s*postgres:[0-9]+\.[0-9]+(-[a-z0-9]+)?$' \
  | grep -vE '^\s+image:\s*mcr\.microsoft\.com/mssql/server:[0-9]{4}-CU[0-9]+-ubuntu-[0-9]+\.[0-9]+$' || true)"
[ -z "$partial_images" ] || printf '%s\n' "$partial_images" | sed 's/^ */    -> /'
check "partially pinned image tags" 0 "$(printf '%s' "$partial_images" | grep -c 'image:' || true)"

echo "== 異常系: 新規・置換サービスのホストポートが loopback 以外に公開されていない =="
# 公開ポート数（published）と 127.0.0.1 バインド数が一致しなければ、0.0.0.0 公開が混入している。
check_loopback_ports() { # check_loopback_ports <service>
  local cfg published
  cfg="$(docker compose --profile "$1" config "$1" 2>/dev/null)"
  published="$(printf '%s\n' "$cfg" | grep -cE '^\s+published:')"
  # 設定の解決に失敗すると両方 0 になり一致してしまうため、公開ポートがあること自体も確かめる。
  check "$1 has published ports" yes "$([ "$published" -gt 0 ] && echo yes || echo no)"
  check "$1 ports bound to 127.0.0.1" "$published" \
    "$(printf '%s\n' "$cfg" | grep -cE '^\s+host_ip: 127\.0\.0\.1$')"
}
check_loopback_ports fluentd
check_loopback_ports rustfs
check_loopback_ports kafka-ui
check_loopback_ports mongodb
check "k6 publishes no host ports" 0 \
  "$(docker compose --profile k6 config k6 2>/dev/null | grep -cE '^\s+published:')"

echo "== 異常系: 取得できなくなった MinIO イメージが残っていない（#14）=="
# minio/minio は上流 archive により公式イメージが取得不能。1 つでも残ると --profile all が起動できない。
check "no minio/minio image" 0 \
  "$(docker compose --profile all config 2>/dev/null | grep -cE '^\s+image:\s*(quay\.io/)?minio/minio:')"

echo "== MongoDB は 8.0 系の完全なバージョンに固定する（#24）=="
# 一部指定（mongo:7 / mongo:8）の検出は汎用の「一部指定のタグ」チェック（#26）が担う。ここでは 8.0 系であることを見る。
mongo_cfg="$(docker compose --profile mongodb config mongodb 2>/dev/null)"
check "mongodb image pinned to mongo:8.0.<patch>" 1 \
  "$(printf '%s\n' "$mongo_cfg" | grep -cE '^\s+image:\s*mongo:8\.0\.[0-9]+$')"

echo "== 異常系: RustFS を root で動かしていない（イメージ既定の非 root ユーザーを使う）=="
check "rustfs runs as non-root" 0 \
  "$(docker compose --profile rustfs config rustfs 2>/dev/null | grep -cE '^\s+user:\s*\"?(root|0)')"

echo "== 異常系: k6 の送信先 Prometheus が remote write を受信できる =="
# 受信口が無効だと k6 の送信は 404 で失敗し、試験は成功したように見えて結果だけ欠落する。
check "prometheus remote write receiver" 1 \
  "$(docker compose --profile prometheus config prometheus 2>/dev/null | grep -c -- '--web.enable-remote-write-receiver')"

echo "== 異常系: Tempo の OTLP 受信口が全インターフェースで待ち受ける（#25）=="
# Tempo 2.10 は受信口の既定が 127.0.0.1（2.6 は 0.0.0.0）。明示を消すと他コンテナからのトレースが黙って届かない。
check "tempo otlp grpc/http bind 0.0.0.0" 2 \
  "$(grep -cE '^[[:space:]]+endpoint:[[:space:]]*"?0\.0\.0\.0:(4317|4318)"?[[:space:]]*(#.*)?$' monitoring/tempo/tempo.yaml)"

echo "== 異常系: Loki のボリュームが実際の保存先（/loki）にマウントされている（#13）=="
# イメージ同梱設定の path_prefix は /loki。ここから外すと、コンテナを作り直すたびにログが消える。
check "loki-data mounted at /loki" 1 \
  "$(docker compose --profile loki config loki 2>/dev/null | grep -A3 -E '^\s+- type: volume' | grep -A2 -E 'source: loki-data$' | grep -cE '^\s+target: /loki$')"

echo "== 異常系: distroless の Loki / Tempo にシェル前提の healthcheck を置かない（#25）=="
# sh も wget も無いイメージでは CMD-SHELL の healthcheck が永久に失敗し、正常でも unhealthy になる。
check "loki has no shell-based healthcheck" 0 \
  "$(docker compose --profile loki config loki 2>/dev/null | grep -cE 'CMD-SHELL|wget')"
check "tempo has no shell-based healthcheck" 0 \
  "$(docker compose --profile tempo config tempo 2>/dev/null | grep -cE 'CMD-SHELL|wget')"

echo "== 異常系: 同一メジャー内の更新前のタグに戻っていない（#25）=="
check "no pre-#25 image tags" 0 \
  "$(docker compose --profile all config 2>/dev/null | grep -cE '^\s+image:\s*(grafana/loki:3\.1\.1|grafana/tempo:2\.6\.1|opensearchproject/opensearch(-dashboards)?:2\.17\.1|axllent/mailpit:v1\.30\.6|grafana/grafana:13\.1\.1|prom/prometheus:v3\.13\.2|apache/kafka:4\.3\.1|redis/redisinsight:3\.8\.0|mcr\.microsoft\.com/mssql/server:2022-CU26-ubuntu-22\.04|amazon/dynamodb-local:3\.3\.0|adminer:5\.5\.0)$')"

echo
echo "結果: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
