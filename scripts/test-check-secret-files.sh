#!/usr/bin/env bash
# scripts/check-secret-files.sh のテスト（Docker 不要・一時的な Git リポジトリで完結）。
# 「秘匿ファイルが追跡・追加されようとしていたら落とし、それ以外は通す」ことの証明。
#
#   使い方: ./scripts/test-check-secret-files.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ROOT="$(pwd)"
CHECK="$ROOT/scripts/check-secret-files.sh"

pass=0
fail=0
check() { # check <説明> <expected> <actual>
  if [ "$2" = "$3" ]; then
    printf "  \033[32mPASS\033[0m %s (=%s)\n" "$1" "$3"; pass=$((pass + 1))
  else
    printf "  \033[31mFAIL\033[0m %s (expected=%s actual=%s)\n" "$1" "$2" "$3"; fail=$((fail + 1))
  fi
}
read_fixture() { grep -vE '^[[:space:]]*(#|$)' "$1"; }
# フィクスチャが消える・空になると下のループが 0 回で終わり、検査しないまま PASS してしまう。
for fx in scripts/testdata/secret-files.txt scripts/testdata/non-secret-files.txt; do
  check "$fx has entries" yes "$([ "$(read_fixture "$fx" 2>/dev/null | grep -c .)" -gt 0 ] && echo yes || echo no)"
done

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT

# new_repo <名前> [--with-gitignore]: 空の Git リポジトリを作り、そのパスを返す。
# --with-gitignore を付けると、このリポジトリの .gitignore を置く（実運用と同じ無視ルール）。
new_repo() {
  local dir="$WORK/$1"
  mkdir -p "$dir" && git -C "$dir" init -q || return 1
  [ "${2:-}" = "--with-gitignore" ] && cp "$ROOT/.gitignore" "$dir/.gitignore"
  echo "$dir"
}
# put <repo> <path>...: ファイルを作る（中身は問わない。判定はファイル名だけ）。
put() {
  local repo="$1"; shift
  local p
  for p in "$@"; do mkdir -p "$repo/$(dirname "$p")" && echo dummy >"$repo/$p"; done
}
# run_check <repo>: リポジトリ内で検査を実行し、「終了コード」を返す。出力は $WORK/out に残す。
run_check() { (cd "$1" && bash "$CHECK") >"$WORK/out" 2>&1; echo $?; }
listed() { grep -qxF -- "  $1" "$WORK/out" && echo yes || echo no; }

echo "== 正常系: 秘匿ファイルが無ければ 0 で終わる =="
repo="$(new_repo clean --with-gitignore)"
put "$repo" README.md
git -C "$repo" add -A
check "clean repository -> rc 0" 0 "$(run_check "$repo")"

echo "== 正常系: 公開証明書・公開鍵・テンプレート・型定義は検出しない =="
# .gitignore を置かず、すべて「無視されていない未追跡ファイル」として検査に掛ける。
repo="$(new_repo non-secret)"
# mapfile は bash 4 以降のため使わない（macOS 標準の bash は 3.2）。
while IFS= read -r path; do put "$repo" "$path"; done < <(read_fixture scripts/testdata/non-secret-files.txt)
put "$repo" front/.env.d.ts .env.sample .env.template .env.dist
check "non-secret files -> rc 0" 0 "$(run_check "$repo")"

echo "== 異常系: 無視されていない秘匿ファイルを 1 件ずつ検出する（.gitignore の漏れ）=="
# .gitignore の範囲と検出の範囲が一致していることの証明（同じフィクスチャを validate-gitignore.sh も使う）。
while IFS= read -r path; do
  repo="$(new_repo "untracked-$(echo "$path" | tr '/.' '__')")"
  put "$repo" "$path"
  check "untracked $path -> rc 1" 1 "$(run_check "$repo")"
  check "untracked $path is listed" yes "$(listed "$path")"
done < <(read_fixture scripts/testdata/secret-files.txt)

echo "== 異常系: git add -f で追跡された秘匿ファイルを検出する（.gitignore は追跡済みに効かない）=="
repo="$(new_repo forced --with-gitignore)"
put "$repo" README.md config/master.key front/.env.local
git -C "$repo" add -A
git -C "$repo" add -f config/master.key front/.env.local
check "force-added secrets -> rc 1" 1 "$(run_check "$repo")"
check "force-added config/master.key is listed" yes "$(listed config/master.key)"
check "force-added front/.env.local is listed" yes "$(listed front/.env.local)"
check "README.md is not listed" no "$(listed README.md)"

echo "== 準正常系: .gitignore で無視されている未追跡の秘匿ファイルは検出しない =="
# 手元に鍵や .env があること自体は正常。コミットされる経路に無ければ落とさない。
repo="$(new_repo ignored --with-gitignore)"
put "$repo" README.md config/master.key .env certs/server.pem
check "ignored untracked secrets -> rc 0" 0 "$(run_check "$repo")"

echo "== 異常系: Git リポジトリの外では 0 以外で失敗する（判定できないのに通さない）=="
outside="$WORK/not-a-repo"
mkdir -p "$outside"
rc="$( (cd "$outside" && GIT_CEILING_DIRECTORIES="$WORK" bash "$CHECK") >/dev/null 2>&1; echo $?)"
check "outside a repository -> rc 2" 2 "$rc"

echo "== 正常系: このリポジトリの追跡済み・未追跡ファイルに秘匿ファイルが無い =="
check "this repository -> rc 0" 0 "$(run_check "$ROOT")"

echo
echo "結果: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
