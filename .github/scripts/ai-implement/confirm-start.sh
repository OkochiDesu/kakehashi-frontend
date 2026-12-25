#!/usr/bin/env bash
# ラベルの付け間違いで実装が始まらないように、始めてよいかを確かめる。
#
# 目的
#   ラベルを付けるとすぐに始まると、付け間違えただけで Claude の利用枠を使い、不要な PR もできる。
#   取り消せる時間を作り、PR が重なるのも防ぐ。
#
# 全体の流れ
#
#   きっかけ: ai-implement.yml の start ジョブ。ラベルを「Issue_Workflows実行中」に変える前
#     1. GitHub Actions が始めた実行（毎日の改善）なら、daily-improve.yml が作った、開いている Issue かを確かめる。違えば始めない
#     2. この Issue から作った PR が開いていれば、始めずに Issue で知らせる
#     3. ラベルで始まったときは少し待ち、その間に人間がラベルを外していれば、始めない
#   結果: ステップの出力 go に true か false を書く
#
# 使い方: bash .github/scripts/ai-implement/confirm-start.sh
# 使う環境変数: GH_TOKEN、GH_REPO、ISSUE_NUMBER、START_LABEL（始めるときのラベル）、WAIT_SECONDS（待つ秒数）、DAILY_LABEL（毎日の改善の Issue のラベル）と、GitHub Actions が用意する GITHUB_*
set -euo pipefail

# 人間のラベルなしで始めてよいのは、毎日の改善の Issue だけ（docs/adr/infra-0025-daily-improve.md）。
# やり直した人ではなく、最初に始めた人（GITHUB_ACTOR）で見分ける
if [ "$GITHUB_ACTOR" = "github-actions[bot]" ]; then
  daily=$(gh issue view "$ISSUE_NUMBER" --json author,labels,state \
    | jq --arg label "$DAILY_LABEL" '.author.login == "app/github-actions" and .state == "OPEN" and any(.labels[]; .name == $label)')
  if [ "$daily" != true ]; then
    echo "go=false" >> "$GITHUB_OUTPUT"
    echo "::error::毎日の改善の Issue ではないため、実装を始めませんでした"
    exit 1
  fi
fi

# ブランチの名前は ai-implement.yml の publish ジョブで決めている
pr_url=$(gh pr list --state open --limit 200 --json headRefName,isCrossRepository,url \
  | jq -r --arg prefix "ai/issue-${ISSUE_NUMBER}-" \
      '[.[] | select((.isCrossRepository | not) and (.headRefName | startswith($prefix)))][0].url // ""')
if [ -n "$pr_url" ]; then
  echo "go=false" >> "$GITHUB_OUTPUT"
  gh issue comment "$ISSUE_NUMBER" --body "この Issue から作った PR が開いているため、実装を始めませんでした: ${pr_url}

作り直すときは、先にその PR を閉じてから、「${START_LABEL}」ラベルをもう一度付けてください。"
  bash "$(dirname "$0")/set-status.sh" "Issue_PR作成済み"
  exit 0
fi

if [ "$GITHUB_EVENT_NAME" = issues ]; then
  sleep "$WAIT_SECONDS"
  # 今ラベルがあるかではなく、外した記録を見る。外して本文を直し、付け直したときに、古い本文で始めないため（付け直した分は別の実行が始める）。
  # 前の実行の後始末で bot が外した記録は、取り消しではないので数えない
  labeled_at=$(jq -r '.issue.updated_at' "$GITHUB_EVENT_PATH")
  removed=$(gh api --paginate "repos/${GH_REPO}/issues/${ISSUE_NUMBER}/events?per_page=100" \
    | jq -rs --arg label "$START_LABEL" --arg since "$labeled_at" \
        '[add[] | select(.event == "unlabeled" and .label.name == $label and .actor.type != "Bot" and .created_at > $since)] | length')
  if [ "$removed" -gt 0 ]; then
    echo "go=false" >> "$GITHUB_OUTPUT"
    echo "::notice::ラベルが外されたため、実装を始めませんでした"
    exit 0
  fi
fi

echo "go=true" >> "$GITHUB_OUTPUT"
