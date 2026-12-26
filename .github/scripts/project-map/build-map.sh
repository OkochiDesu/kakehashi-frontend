#!/usr/bin/env bash
# リポジトリのファイルから、構成の地図（1つの HTML）を作る。
#
# 目的
#   GitHub の設定、CI、ワークフロー、Claude Code、アプリの関係は、複数のフォルダに分かれていて、初めて見る人には全体が分からない。
#   人間が図を直す形にすると、直し忘れて古くなる。ファイルの中身と先頭のコメントから、毎回すべてを作り直す。
#
# 全体の流れ
#
#   きっかけ: project-map.yml の build ジョブ、試験、または手元での実行
#     1. 地図に載せるファイルを読み、ワークフローとラベルの一覧は YAML も読み取る
#     2. main の保護の設定を GitHub から読む。読めなければ、その内容だけを省く
#     3. 点と矢印を作る                    … collect.jq
#     4. docs/map/index.html に埋め込み、出力先に書く
#   結果: 出力先に index.html ができる。手書きの部分（docs/map/extra.json と、.github/docs/README.md の表）が、ないファイルを指していれば、終了コード 1 にする
#
# 使い方: bash .github/scripts/project-map/build-map.sh <出力先のフォルダ>
#           手元では mise x yq@latest -- bash .github/scripts/project-map/build-map.sh build/map
# 使う環境変数: GH_TOKEN（なければ手元の gh の認証）、GH_REPO（なければ OkochiDesu/kakehashi-frontend）
#
# 前提
#   - yq（mikefarah 版）が要る。GitHub Actions の ubuntu-latest には入っている
#   - Git に登録したファイルだけを読む
set -euo pipefail

out="$1"
here=$(cd "$(dirname "$0")" && pwd)
repo="${GH_REPO:-OkochiDesu/kakehashi-frontend}"
yq --version > /dev/null 2>&1 || { echo "yq が動きません。mise x yq@latest -- を前に付けて実行してください" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git ls-files -- .github .claude .devcontainer .githooks docs app test package.json tsconfig.json pnpm-workspace.yaml .nuxtrc "*.config.ts" "*.config.mjs" mise.toml CLAUDE.md README.md SECURITY.md \
  | while IFS= read -r path; do
      # 消した後、まだ commit していないファイルは飛ばす
      [ -f "$path" ] || continue
      case "$path" in
        .github/labels.yml)
          yq -o=json '.' "$path" > "$work/yaml.json"
          jq -n --arg path "$path" --rawfile text "$path" --slurpfile yaml "$work/yaml.json" '{path: $path, text: $text, labels: $yaml[0]}' ;;
        .github/workflows/*.yml)
          yq -o=json '.' "$path" > "$work/yaml.json"
          jq -n --arg path "$path" --rawfile text "$path" --slurpfile yaml "$work/yaml.json" '{path: $path, text: $text, yaml: $yaml[0]}' ;;
        *.md | *.yml | *.yaml | *.json | *.sh | *.jq | *.awk | *.vue | *.ts | *.mjs | *.toml | .nuxtrc | .githooks/* | */Dockerfile)
          jq -n --arg path "$path" --rawfile text "$path" '{path: $path, text: $text}' ;;
      esac
    done | jq -s . > "$work/files.json"

# main に効いている決まり。保護（ruleset）が複数に分かれていても、まとめて返る。公開のリポジトリなら、読み取りの権限だけで読める
if rules=$(gh api "repos/${repo}/rules/branches/main" 2> /dev/null) && jq -e 'length > 0' <<< "$rules" > /dev/null; then
  jq '{rules: .}' <<< "$rules" > "$work/ruleset.json"
else
  echo "main の保護の設定を読めなかったので、必須の検査は地図に出しません" >&2
  echo null > "$work/ruleset.json"
fi

jq -f "$here/collect.jq" --slurpfile extra_file docs/map/extra.json --slurpfile ruleset_file "$work/ruleset.json" \
  --arg repo "$repo" --arg commit "$(git rev-parse HEAD)" --arg date "$(git log -1 --format=%cs)" \
  "$work/files.json" > "$work/map.json"

mkdir -p "$out"
# </script> などで HTML が途中で終わらないように、< を置き換えて埋め込む
jq -c . "$work/map.json" | sed 's/</\\u003c/g' > "$work/embed.json"
awk -v data="$work/embed.json" '/^__MAP_DATA__$/ { while ((getline line < data) > 0) print line; next } { print }' \
  docs/map/index.html > "$out/index.html"
jq -r '"地図を作りました: 点 \(.nodes | length)、矢印 \(.edges | length)", (.nodes[] | select((.summary // "") == "") | "  説明がありません: \(.id)")' "$work/map.json"
