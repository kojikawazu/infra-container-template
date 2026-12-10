#!/usr/bin/env bash
# jq のフィルタは単一引用符で渡す（$s 等は jq の変数で、シェルに展開させない）。
# shellcheck disable=SC2016
# compose 構成の検証テスト（Docker デーモン不要・`docker compose config` のみで完結）。
# インフラテンプレの「テスト」= 構成定義が正しくマージ・解決でき、各 profile が意図通りに
# サービスを選択できることの証明。CI でもローカルでも実行可能。
#
#   使い方: ./scripts/validate-compose.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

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

echo "== 前提: 解決済みの設定を構造化データ（JSON）で取得できる（#18）=="
# 以降の不変条件は `docker compose config --format json` を jq で判定する。行単位の grep と違い、
# YAML の書き方（短縮形・長形式・引用符）に左右されず、include 先の記述も解決済みの形で見られる。
# 取得に失敗したら NO_JSON を返し、「違反 0 件」と取り違えて PASS しないようにする。
NO_JSON="no-json"
CFG_JSON=""
if command -v jq >/dev/null 2>&1; then
  CFG_JSON="$(docker compose --profile all --profile k6 config --format json 2>/dev/null)" || CFG_JSON=""
  check "jq is installed" yes yes
else
  check "jq is installed" yes no
fi
json_ok=no
jq -e '(.services | length) > 0' <<<"$CFG_JSON" >/dev/null 2>&1 && json_ok=yes
check "docker compose config --format json resolves services" yes "$json_ok"
q() { # q <jq のフィルタ> [jq の引数...]: 解決済み設定に jq を当てる。取得できていなければ NO_JSON。
  if [ "$json_ok" != yes ]; then echo "$NO_JSON"; return; fi
  jq -r "$@" <<<"$CFG_JSON"
}
expect_none() { # expect_none <説明> <違反の一覧（1 行 1 件）>: 違反を表示し、0 件であることを確かめる。
  if [ "$2" = "$NO_JSON" ]; then check "$1" 0 "$NO_JSON"; return; fi
  [ -z "$2" ] || printf '%s\n' "$2" | sed 's/^/    -> /'
  check "$1" 0 "$(printf '%s' "$2" | grep -c . || true)"
}

echo "== 異常系: 全サービスの公開ポートが 127.0.0.1 にバインドされている（#18）=="
# 0.0.0.0 公開は同一 LAN の他端末から到達できる（.claude/rules/security.md）。サービスを足しても自動で対象になる。
published_total="$(q '[.services[] | (.ports // [])[] | select(.published != null)] | length')"
check "published ports exist" yes "$([ "$published_total" -gt 0 ] 2>/dev/null && echo yes || echo no)"
expect_none "ports not bound to 127.0.0.1" \
  "$(q '.services | to_entries[] | .key as $s | (.value.ports // [])[]
        | select(.published != null and .host_ip != "127.0.0.1")
        | "\($s) \(.host_ip // "0.0.0.0"):\(.published) -> \(.target)"')"
check "k6 publishes no host ports" 0 \
  "$(q '[(.services.k6.ports // [])[] | select(.published != null)] | length')"

echo "== 異常系: 禁止された権限設定が無い（#18）=="
# 既定で使わないもの（.claude/rules/security.md）: privileged・ホストの名前空間・docker.sock・ホストパスへの書き込み。
expect_none "privileged: true" \
  "$(q '.services | to_entries[] | select(.value.privileged == true) | .key')"
expect_none "host namespaces (network_mode / pid / ipc = host)" \
  "$(q '.services | to_entries[] | .key as $s | .value | to_entries[]
        | select((.key == "network_mode" or .key == "pid" or .key == "ipc") and .value == "host")
        | "\($s) \(.key)=host"')"
# docker.sock のマウントはコンテナからホストの Docker を操作できる（実質ホスト権限）。LocalStack は opt-in でコメントアウト。
expect_none "docker.sock mounts" \
  "$(q '.services | to_entries[] | .key as $s | (.value.volumes // [])[]
        | select(((.source // "") | test("docker\\.sock")) or ((.target // "") | test("docker\\.sock")))
        | "\($s) \(.source) -> \(.target)"')"
expect_none "writable bind mounts (host paths must be read_only)" \
  "$(q '.services | to_entries[] | .key as $s | (.value.volumes // [])[]
        | select(.type == "bind" and (.read_only // false) != true)
        | "\($s) \(.source) -> \(.target)"' | sed "s#$(pwd)/#./#")"
# root 実行は理由を docs/06-security-specification.md に記載したサービスだけに許す。
#   - dynamodb: named volume への書き込み権限の確保（イメージ既定ユーザーでは書けない）
ROOT_ALLOWED="dynamodb"
expect_none "root users outside the allowlist ($ROOT_ALLOWED)" \
  "$(q --arg allow "$ROOT_ALLOWED" '($allow | split(" ")) as $ok | .services | to_entries[]
        | select(((.value.user // "") | tostring | test("^(root|0)(:|$)")) and (.key as $k | $ok | index($k) | not))
        | "\(.key) user=\(.value.user)"')"

echo "== 異常系: compose が参照する環境変数と .env.example が一致する（#18）=="
# 参照元は Git で追跡している compose ファイル（解決前の ${VAR}）。任意の変数は .env.example に
# `# VAR=` とコメントで載せればよい（例: LOCALSTACK_AUTH_TOKEN）。
compose_files="$(git ls-files '*compose.yaml' 2>/dev/null)"
ref_vars="$(printf '%s\n' "$compose_files" | sed '/^$/d' | xargs grep -hoE '\$\{[A-Za-z_][A-Za-z0-9_]*' 2>/dev/null \
  | sed 's/^\${//' | LC_ALL=C sort -u)"
example_vars="$(grep -oE '^#?[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=' .env.example 2>/dev/null \
  | sed -E 's/^#?[[:space:]]*//; s/=$//' | LC_ALL=C sort -u)"
# どちらかが空だと下の比較が意味を持たない（読み取り失敗を「差分なし」と取り違えない）。
check "compose references variables" yes "$([ -n "$ref_vars" ] && echo yes || echo no)"
check ".env.example defines variables" yes "$([ -n "$example_vars" ] && echo yes || echo no)"
expect_none "variables referenced by compose but missing from .env.example" \
  "$(LC_ALL=C comm -23 <(printf '%s\n' "$ref_vars") <(printf '%s\n' "$example_vars") | sed '/^$/d')"
# COMPOSE_* は Compose の CLI 自身が .env から読む組み込み変数（例: COMPOSE_PROFILES）。${} では参照されない。
expect_none "variables in .env.example not referenced by compose (stale)" \
  "$(LC_ALL=C comm -13 <(printf '%s\n' "$ref_vars") <(printf '%s\n' "$example_vars") | sed '/^$/d' | grep -v '^COMPOSE_' || true)"
# 中括弧なしの $VAR は上の照合をすり抜ける。コンテナ側で展開させる $$VAR（エスケープ）は対象外。
expect_none "bare \$VAR interpolation in compose files (use \${VAR})" \
  "$(printf '%s\n' "$compose_files" | sed '/^$/d' | xargs grep -nE '(^|[^$])\$[A-Za-z_]' 2>/dev/null || true)"

echo "== 異常系: イメージタグが完全なバージョンで固定されている（再現性の担保・#26 / #18）=="
# `latest` 等の可変タグや一部指定（postgres:17 / redis:7-alpine）は、新しい版が出るたびに中身が変わる
# （実例: pgvector:pg17 が 2026-12-08 に 0.8.x から 1.0.0 へ切り替わった）。
# タグに X.Y.Z の完全なバージョンを含むことを求める。digest 固定（@sha256:）は中身が変わらないので可。
# 版の番号体系が異なる 2 つだけを例外とする:
#   - postgres: v10 以降は MAJOR.MINOR が完全な版（17.12）
#   - MSSQL: CU 番号付きタグ（2022-CU27-ubuntu-22.04）
images="$(q '.services | to_entries[] | "\(.key) \(.value.image // "<none>")"')"
check "images resolved" yes "$([ "$images" != "$NO_JSON" ] && [ -n "$images" ] && echo yes || echo no)"
mutable_images=""; untagged_images=""; partial_images=""
if [ "$images" = "$NO_JSON" ]; then
  mutable_images="$NO_JSON"; untagged_images="$NO_JSON"; partial_images="$NO_JSON"
else
  while read -r svc img; do
    [ -n "$svc" ] || continue
    case "$img" in *@sha256:*) continue ;; esac
    name_tag="${img##*/}" # レジストリのポート（localhost:5000/...）をタグと取り違えない
    if [[ "$name_tag" != *:* ]]; then untagged_images+="$svc $img"$'\n'; continue; fi
    tag="${name_tag##*:}"
    if [[ "$tag" =~ ^([0-9]{4}-)?latest$ ]]; then mutable_images+="$svc $img"$'\n'; continue; fi
    [[ "$tag" =~ [0-9]+\.[0-9]+\.[0-9]+ ]] && continue
    [[ "$img" =~ ^postgres:[0-9]+\.[0-9]+(-[a-z0-9]+)?$ ]] && continue
    [[ "$img" =~ ^mcr\.microsoft\.com/mssql/server:[0-9]{4}-CU[0-9]+-ubuntu-[0-9]+\.[0-9]+$ ]] && continue
    partial_images+="$svc $img"$'\n'
  done <<<"$images"
fi
expect_none "mutable image tags (latest)" "${mutable_images%$'\n'}"
expect_none "untagged images" "${untagged_images%$'\n'}"
expect_none "partially pinned image tags" "${partial_images%$'\n'}"

echo "== 異常系: 取得できなくなった MinIO イメージが残っていない（#14）=="
# minio/minio は上流 archive により公式イメージが取得不能。1 つでも残ると --profile all が起動できない。
expect_none "minio/minio images" "$( [ "$images" = "$NO_JSON" ] && echo "$NO_JSON" || grep -E ' (quay\.io/)?minio/minio(:|@|$)' <<<"$images" || true)"

echo "== MongoDB は 8.0 系の完全なバージョンに固定する（#24）=="
# 一部指定（mongo:7 / mongo:8）の検出は上の「一部指定のタグ」が担う。ここでは 8.0 系であることを見る。
check "mongodb image pinned to mongo:8.0.<patch>" yes \
  "$([[ "$(q '.services.mongodb.image // ""')" =~ ^mongo:8\.0\.[0-9]+$ ]] && echo yes || echo no)"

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
expect_none "pre-#25 image tags" "$( [ "$images" = "$NO_JSON" ] && echo "$NO_JSON" || grep -E ' (grafana/loki:3\.1\.1|grafana/tempo:2\.6\.1|opensearchproject/opensearch(-dashboards)?:2\.17\.1|axllent/mailpit:v1\.30\.6|grafana/grafana:13\.1\.1|prom/prometheus:v3\.13\.2|apache/kafka:4\.3\.1|redis/redisinsight:3\.8\.0|mcr\.microsoft\.com/mssql/server:2022-CU26-ubuntu-22\.04|amazon/dynamodb-local:3\.3\.0|adminer:5\.5\.0)$' <<<"$images" || true)"

echo
echo "結果: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
