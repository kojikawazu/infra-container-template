#!/usr/bin/env bash
# 秘匿ファイル（鍵・認証情報・.env）が Git に入る経路に無いことを、ファイル名で検査する。
# CI（.github/workflows/secret-scan.yml）とローカル（PR 作成前の安全チェック）で同じ判定を使う。
#
#   使い方: ./scripts/check-secret-files.sh   （検査したいリポジトリの中で実行する）
#   終了コード: 0=無し / 1=検出 / 2=判定できない（Git リポジトリの外など）
#
# 検査対象は「追跡済み」＋「未追跡で .gitignore に無視されていない」ファイル。
#   - 追跡済み: .gitignore は追跡済みのファイルに効かない（git add -f・無視ルール追加前のコミット）。
#   - 未追跡で無視されていない: 次の git add で入る。.gitignore の漏れを示す。
# 一度 push した秘匿ファイルは履歴から消えない。対処は履歴の書き換えではなく鍵・トークンのローテーション。
# ファイル名で拾えない内容（.crt に紛れた秘密鍵・コードに直書きしたトークン）は gitleaks が見る。
set -uo pipefail

# 範囲は .gitignore の「鍵・認証情報」「環境変数」と揃える（scripts/testdata/ の一覧で両方を検証する）。
SECRET_PATTERN='(^|/)(\.env(\..+)?|[^/]+\.(key|pem|p12|pfx|jks|keystore)|id_rsa|id_dsa|id_ecdsa|id_ed25519|credentials\.json|serviceAccountKey\.json)$'
# テンプレートと型定義は秘匿情報を含まない。除外を広げない（広げた分だけ見逃しが増える）。
ALLOW_PATTERN='\.(example|sample|template|dist)$|\.env\.d\.ts$'

root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "::error::Git リポジトリの中で実行してください（判定できないため失敗扱い）" >&2
  exit 2
}
cd "$root" || exit 2

files="$(git ls-files --cached --others --exclude-standard)" || {
  echo "::error::git ls-files に失敗しました（判定できないため失敗扱い）" >&2
  exit 2
}
found="$(printf '%s\n' "$files" | grep -E "$SECRET_PATTERN" | grep -vE "$ALLOW_PATTERN" || true)"

if [ -n "$found" ]; then
  echo "::error::秘匿ファイルが Git に入る経路にあります。push 済みなら .gitignore への追加では履歴から消えないため、鍵・トークンのローテーションが必要です。"
  printf '%s\n' "$found" | sed 's/^/  /'
  exit 1
fi
echo "OK: 追跡済み・追加予定のファイルに秘匿ファイルはありません"
