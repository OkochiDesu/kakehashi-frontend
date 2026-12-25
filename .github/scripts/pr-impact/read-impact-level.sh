#!/usr/bin/env bash
# PR の影響レベル（小、中、大）を1つ書く。変えたファイルのうち、一番大きいレベルにする。
#
# きっかけ: update-impact-label.sh（開いている PR）と label-closed-prs.sh（マージ済みの PR）
# 使い方: bash .github/scripts/pr-impact/read-impact-level.sh <PR の番号>
# 使う環境変数: GH_TOKEN、GH_REPO
# 結果: GitHub から読み取れなければ、何も書かずに終了コード 1
set -euo pipefail

files=$(bash "$(dirname "$0")/list-files-to-review.sh" "$1")
if [ -z "$files" ]; then echo 小
elif grep -q '^大 ' <<< "$files"; then echo 大
else echo 中; fi
