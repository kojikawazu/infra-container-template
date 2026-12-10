#!/usr/bin/env bash
# .gitignore の検証テスト（Docker 不要・`git check-ignore` のみで完結）。
# 「追跡すべきファイルが無視されていない」「コミットしてはならないファイルが無視される」ことの証明。
# CI でもローカルでも実行可能。
#
#   使い方: ./scripts/validate-gitignore.sh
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
# パスが無視されるかを ignored / tracked / error で返す。
# --no-index: 追跡済みかどうかに関係なく、パターンだけで判定する（ファイルが存在しなくてよい）。
# check-ignore の終了コードは 0=無視される / 1=無視されない / 128=判定失敗。失敗を tracked と取り違えない。
ignore_state() {
  git check-ignore -q --no-index -- "$1" 2>/dev/null
  case $? in
    0) echo ignored ;;
    1) echo tracked ;;
    *) echo error ;;
  esac
}

INITDB_DBS=(postgres mysql mariadb pgvector)

echo "== 正常系: initdb のスキーマ・初期化スクリプトを Git で追跡できる（#16）=="
# 初回起動時に実行されるスクリプトは、他メンバーや CI で初期化を再現するのに必要。
for db in "${INITDB_DBS[@]}"; do
  check "$db initdb/001-schema.sql is tracked" tracked "$(ignore_state "databases/$db/initdb/001-schema.sql")"
  check "$db initdb/002-seed.sh is tracked"    tracked "$(ignore_state "databases/$db/initdb/002-seed.sh")"
done
check "template pgvector initdb/01-enable-vector.sql is tracked" tracked \
  "$(ignore_state databases/pgvector/initdb/01-enable-vector.sql)"

echo "== 準正常系: 手元専用（*.local.*）の initdb ファイルは無視される =="
# 実データや秘密情報を含む初期化は *.local.sql / *.local.sh に置く。entrypoint は initdb 直下しか
# 実行しないため、サブディレクトリではなくファイル名の接尾辞で区別する。
for db in "${INITDB_DBS[@]}"; do
  check "$db initdb/900-seed.local.sql is ignored" ignored "$(ignore_state "databases/$db/initdb/900-seed.local.sql")"
  check "$db initdb/900-seed.local.sh is ignored"  ignored "$(ignore_state "databases/$db/initdb/900-seed.local.sh")"
done

echo "== 準正常系: initdb の実データ dump（圧縮・pg_dump カスタム形式）は無視される =="
for ext in sql.gz sql.xz sql.zst sql.bz2 dump; do
  for db in "${INITDB_DBS[@]}"; do
    check "$db initdb/dump.$ext is ignored" ignored "$(ignore_state "databases/$db/initdb/dump.$ext")"
  done
done

# フィクスチャ（1 行 1 パス。# と空行は無視）を読む。scripts/test-check-secret-files.sh と共有する。
read_fixture() { grep -vE '^[[:space:]]*(#|$)' "$1"; }
# フィクスチャが消える・空になると下のループが 0 回で終わり、検査しないまま PASS してしまう。
for fx in scripts/testdata/secret-files.txt scripts/testdata/non-secret-files.txt; do
  check "$fx has entries" yes "$([ "$(read_fixture "$fx" 2>/dev/null | grep -c .)" -gt 0 ] && echo yes || echo no)"
done

echo "== 準正常系: 鍵・認証情報・.env は無視される（#17）=="
# 誤って git add しても index に入らないこと。対になる検出（追跡済みでも落とす）は check-secret-files.sh。
while IFS= read -r path; do
  check "$path is ignored" ignored "$(ignore_state "$path")"
done < <(read_fixture scripts/testdata/secret-files.txt)

echo "== 正常系: 公開証明書・公開鍵・テンプレート・紛らわしい名前のコードは無視されない（#17）=="
# *.pem は公開証明書と秘密鍵のどちらも入りうるため一律に無視する。公開証明書は *.crt / *.cer で置く。
while IFS= read -r path; do
  check "$path is tracked" tracked "$(ignore_state "$path")"
done < <(read_fixture scripts/testdata/non-secret-files.txt)

echo "== 異常系: 追跡済みのファイルが無視ルールに一致していない =="
# 一致していると、.gitignore の意図とリポジトリの中身が食い違っている（ルールの書き過ぎか、誤コミット）。
tracked_ignored="$(git ls-files -ci --exclude-standard 2>/dev/null)"
[ -z "$tracked_ignored" ] || printf '%s\n' "$tracked_ignored" | sed 's/^/    -> /'
check "tracked files matching ignore rules" 0 "$(printf '%s' "$tracked_ignored" | grep -c . || true)"

echo "== 異常系: 判定に失敗したら PASS にしない =="
# Git リポジトリの外では check-ignore が 128 で失敗する。これを tracked と誤判定しないこと。
check "check-ignore outside a repository -> error" error \
  "$(cd / && GIT_CEILING_DIRECTORIES=/ ignore_state some/file.sql)"

echo
echo "結果: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
