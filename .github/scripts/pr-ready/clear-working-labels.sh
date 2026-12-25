#!/usr/bin/env bash
# AI の作業が終わった PR から、「PR_AIレビュー中」と「PR_AI修正中」を外す。
#
# 目的
#   作業が終わってもラベルが残ると、人間は終わった作業を待ち続ける。
#   逆に、同じ PR で2つの作業（自動修正と競合の解消など）が重なったとき、先に終わった方が外すと、まだ動いていることが分からない。
#   同じ PR の作業が1つも動いていないことを確かめてから外す。
#
# 全体の流れ
#
#   きっかけ: AI を動かすワークフロー（ai-review.yml、ai-fix.yml、ai-resolve-conflict.yml）の最後のジョブと、
#             そのジョブが動かなかったときに拾う、pr-ready.yml の update ジョブ
#     1. ラベルが付いた、開いている PR を探す。なければ終わる
#     2. そのラベルを付けるワークフローの、終わっていない実行を集める。この処理を動かしている実行は除く
#     3. 同じ PR の実行が1つもなければ外す。どの PR の実行かは、実行の名前の最後の「（ブランチ）」か「（#番号）」で見分ける
#   結果: 読み取りか、ラベルを外すのに失敗したら、残りを調べた後で終了コード 1
#
# 使い方: bash .github/scripts/pr-ready/clear-working-labels.sh
# 使う環境変数: GH_TOKEN、GH_REPO、GITHUB_RUN_ID、REVIEWING_LABEL（AI レビュー）、FIXING_LABEL（自動修正と、競合の解消）。ラベルは、調べるものだけを渡す
#
# 前提
#   - 3つのワークフローの run-name は、上の形で終わらせる（違っていれば test-pr-ready.sh が見つける）
#   - 先に PR のラベルを、後で実行を読む。逆にすると、その間に始まった実行のラベルを外してしまう
set -euo pipefail

failed=0
clear_label() { # clear_label <ラベル> <ワークフローのファイル...>
  local label="$1" prs number branch workflow running="" titles
  shift
  prs=$(gh pr list --state open --label "$label" --limit 100 --json number,headRefName --jq '.[] | "\(.number) \(.headRefName)"') || return 1
  [ -n "$prs" ] || return 0
  for workflow in "$@"; do
    titles=$(gh run list --workflow "$workflow" --limit 50 --json databaseId,status,displayTitle \
      --jq ".[] | select(.status != \"completed\" and .databaseId != ${GITHUB_RUN_ID}) | .displayTitle") || return 1
    running+="$titles"$'\n'
  done
  while read -r number branch; do
    if grep -qF -e "（${branch}）" -e "（#${number}）" <<< "$running"; then
      echo "#${number}: 同じ PR の作業が動いているので、${label} を残します"
      continue
    fi
    gh pr edit "$number" --remove-label "$label" || return 1
    echo "#${number}: ${label} を外しました"
  done <<< "$prs"
}

[ -z "${REVIEWING_LABEL:-}" ] || clear_label "$REVIEWING_LABEL" ai-review.yml || failed=1
[ -z "${FIXING_LABEL:-}" ] || clear_label "$FIXING_LABEL" ai-fix.yml ai-resolve-conflict.yml || failed=1
if [ "$failed" = 1 ]; then echo "::error::AI の作業中のラベルを、調べられないか外せなかった PR があります。次に pr-ready.yml が動いたときに、もう一度調べます"; fi
exit "$failed"
