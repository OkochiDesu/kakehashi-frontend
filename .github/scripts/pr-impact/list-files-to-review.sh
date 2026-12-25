#!/usr/bin/env bash
# PR が変えたファイルのうち、人間が確かめる必要があるものを出す。
#
# 目的
#   影響の小さい PR は、人間が見ずにマージする。どのファイルなら任せてよいかを1か所で決め、
#   AI レビューを動かすか（select-pr.sh）、ラベルを付けるか（update-pr-ready.sh）、マージしてよいか（check-review-needed.sh）の判断が食い違わないようにする。
#
# 全体の流れ
#
#   きっかけ: 上の3つのスクリプト
#     1. PR が変えたファイルを読む
#     2. 影響レベルが中か大のものを選ぶ                   … files-to-review.jq
#   結果: 人間が確かめるファイルを、1行に1つずつ「<レベル> <パス>」の形で書く。1つもなければ何も書かない。読み取れなければ終了コード 1
#
# 使い方: bash .github/scripts/pr-impact/list-files-to-review.sh <PR の番号>
# 使う環境変数: GH_TOKEN、GH_REPO
#
# 前提
#   - 消したファイルと、名前を変えたファイルは、種類によらず人間が確かめる
#   - レベルの分け方は docs/workflows/pr-impact.md、理由は docs/adr/infra-0026-auto-merge.md
set -euo pipefail

files=$(gh api --paginate "repos/${GH_REPO}/pulls/$1/files?per_page=100" | jq -s '[add[]? | {filename, status}]')
total=$(gh api "repos/${GH_REPO}/pulls/$1" --jq .changed_files)
# GitHub が返すのは3,000件まで。足りないまま判定すると、見ていないファイルを任せてしまう
if [ "$(jq length <<< "$files")" != "$total" ]; then
  echo "::error::#$1: 変えたファイルをすべて読み取れませんでした" >&2
  exit 1
fi
jq -rf "$(dirname "$0")/files-to-review.jq" <<< "$files"
