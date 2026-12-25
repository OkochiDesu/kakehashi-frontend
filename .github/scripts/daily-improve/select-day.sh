#!/usr/bin/env bash
# 今日の改善を始めてよいかを決め、前に出した改善の一覧を作る。
#
# 目的
#   人間が確認していない PR があるのに毎日増やすと、確認が追いつかなくなる。同じ改善を何度も出すのも防ぐ。
#
# 全体の流れ
#
#   きっかけ: daily-improve.yml の select ジョブ
#     1. ラベル LABEL の付いた Issue のうち、GitHub Actions が作ったものを集める
#     2. 開いているものがあれば、始めない
#     3. なければ、前に出したものの題名と結果（対応したか、見送ったか）を一覧にする
#   結果: ステップの出力 go に true か false、history に一覧を書く
#
# 使い方: bash .github/scripts/daily-improve/select-day.sh
# 使う環境変数: GH_TOKEN、GH_REPO、LABEL と、GitHub Actions が用意する GITHUB_OUTPUT
#
# 前提
#   - Issue は、PR をマージすると閉じる。PR をマージせずに閉じたときは、人間が Issue も閉じるまで次を始めない
set -euo pipefail

issues=$(gh issue list --state all --label "$LABEL" --limit 100 --json number,title,state,stateReason,author \
  | jq '[.[] | select(.author.login == "app/github-actions")]')
open=$(jq -r '[.[] | select(.state == "OPEN") | "#\(.number)"] | join("、")' <<< "$issues")
if [ -n "$open" ]; then
  echo "::notice::前の改善（${open}）が終わっていないので、今日は始めません"
  echo "go=false" >> "$GITHUB_OUTPUT"
  exit 0
fi

delim="EOF_$(openssl rand -hex 8)"
{
  echo "go=true"
  echo "history<<$delim"
  jq -r 'if . == [] then "なし" else .[] | "- \(if .stateReason == "NOT_PLANNED" then "見送り" else "対応済み" end): \(.title | gsub("[\r\n]"; " "))" end' <<< "$issues"
  echo "$delim"
} >> "$GITHUB_OUTPUT"
