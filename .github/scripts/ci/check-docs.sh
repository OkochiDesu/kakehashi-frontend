#!/usr/bin/env bash
# 文書のリンク切れと、docs/ と .github/docs/ の目次への載せ忘れを調べる。
#
# 目的
#   AI も人間も目次から文書を探すので、リンク切れや載せ忘れがあると、必要なルールに気づけない。
#   文書が増えても目次が正しいことを、CI で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. Markdown から、リポジトリの中へのリンクを取り出し、リンク先があるか調べる
#     2. docs/ の各フォルダと .github/docs/ で、README.md の目次に載っていない文書を探す
#   結果: 見つかったものをすべて表示し、1つでもあれば終了コード 1 にする
#
# 使い方: bash .github/scripts/ci/check-docs.sh（調べたいリポジトリの中で実行する）
#
# 前提
#   - 調べるのは、Git で管理している Markdown だけ
#   - 外部のサイトと、見出しへのリンク（#）が正しいかは調べない
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
failures=0
report() { # report <ファイル> <内容>
  echo "::error file=$1::$1: $2"
  failures=$((failures + 1))
}

# リポジトリの中へのリンク先を1行ずつ出す。コードの中の例はリンクではないので除く
links() {
  awk '/^[[:space:]]*```/ { code = !code; next } !code { gsub(/`[^`]*`/, ""); print }' "$1" \
    | { grep -oE '\]\([^)[:space:]]+' || true; } \
    | sed -E 's/^\]\(//; s/[#?].*$//' \
    | { grep -vE '^([a-z]+:.*)?$' || true; }
}

# tech-writing の references/ は、外部の文書をそのままコピーしたものなので調べない
while IFS= read -r file; do
  while IFS= read -r link; do
    # GitHub の画面（Issue、PR、Actions）へのリンクは、ファイルではない
    case "$link" in
      ../../issues | ../../pulls | ../../actions/* | ../../../issues | ../../../pulls | ../../../actions/*) continue ;;
    esac
    if [ ! -e "$(dirname "$file")/$link" ]; then
      report "$file" "リンク先がありません: $link"
    fi
  done < <(links "$file")
done < <(git ls-files -- '*.md' ':!.claude/skills/tech-writing/references/')

# 目次にない文書は、AI も人間も気づけない
for index in docs/*/README.md .github/docs/README.md; do
  [ -f "$index" ] || continue
  dir=$(dirname "$index")
  listed=$(links "$index")
  while IFS= read -r file; do
    name=${file#"$dir"/}
    if [ "$name" != README.md ] && ! grep -qxF -- "$name" <<< "$listed"; then
      report "$index" "目次に載っていない文書があります: $name"
    fi
  done < <(git ls-files -- "$dir/*.md")
done

if [ "$failures" -gt 0 ]; then
  echo "${failures}件の問題があります"
  exit 1
fi
echo "リンク切れと、目次への載せ忘れはありません"
