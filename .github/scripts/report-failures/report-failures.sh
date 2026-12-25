#!/usr/bin/env bash
# main で動いたワークフローが失敗していたら、ワークフローごとに Issue を作って、人間に知らせる。
#
# 目的
#   main で動くワークフロー（AI レビュー、自動修正など）が失敗しても、PR に知らせが出ないことがある。
#   kakehashi-backend#38 の後の自動修正は、使ってよい Action の一覧への登録漏れで、ジョブが1つも動かずに止まった（startup_failure）。
#   Actions の画面を見なければ気づけなかったので、失敗を毎日調べて Issue にする。
#
# 全体の流れ
#
#   きっかけ: report-failures.yml。毎日1回と、手動の実行
#     1. main で、直近の HOURS 時間に終わった実行のうち、失敗したものを集める。終わった時刻（updatedAt）で選ぶ。
#        作られた時刻で選ぶと、毎日の実行のときにまだ動いていた実行が、どの日にも数えられないため
#        失敗とみなすのは、failure、startup_failure、timed_out
#     2. ワークフローごとに、次のどちらかなら Issue を作らない
#          - 最後の失敗の後に、同じワークフローが main で成功している（人間がすでに直した）
#          - 同じ題の Issue が開いている
#     3. 残ったワークフローごとに、Issue を作る
#   結果: 作った Issue の URL を出力する。失敗がなければ何もしない
#
# 使い方: bash .github/scripts/report-failures/report-failures.sh
# 使う環境変数: GH_TOKEN、GH_REPO、HOURS（調べる時間。なければ 26）と、GitHub Actions が用意する GITHUB_REPOSITORY_OWNER
#
# 前提
#   - 同じワークフローの失敗は、Issue を閉じるまで1つにまとめる。閉じた後に失敗すれば、新しく作る
#   - 調べる時間は、毎日の実行が遅れても前の日と重なるよう、24時間より長くする。重なった分は、開いている Issue で1つにまとまる
#   - Issue は GitHub Actions のトークンで作るので、Issue の作成で動くワークフロー（label-new-issue.yml）は動かない
set -euo pipefail

hours="${HOURS:-26}"
since=$(date -u -d "${hours} hours ago" +%Y-%m-%dT%H:%M:%SZ)

all=$(gh run list --branch main --limit 200 --json databaseId,workflowName,conclusion,createdAt,updatedAt,event,url)
failed=$(jq --arg since "$since" '[.[] | select(.updatedAt >= $since)
  | select(.conclusion == "failure" or .conclusion == "startup_failure" or .conclusion == "timed_out")]' <<< "$all")

if [ "$(jq length <<< "$failed")" = 0 ]; then
  echo "直近 ${hours} 時間に、main で失敗したワークフローはありません"
  exit 0
fi

open=$(gh issue list --state open --limit 200 --json title --jq '.[].title')

while IFS= read -r workflow; do
  title="Actions の失敗: ${workflow}"
  # 最後の失敗の後に成功していれば、直ったとみなす。skipped（条件に合わず動かなかった）は、直った証拠にしない
  last=$(jq -r --arg workflow "$workflow" '[.[] | select(.workflowName == $workflow) | .createdAt] | max' <<< "$failed")
  if jq -e --arg workflow "$workflow" --arg last "$last" \
    'any(.[]; .workflowName == $workflow and .conclusion == "success" and .createdAt > $last)' <<< "$all" > /dev/null; then
    echo "「${workflow}」は、最後の失敗の後に成功しているので、Issue を作りません"
    continue
  fi
  if grep -qxF -- "$title" <<< "$open"; then
    echo "「${title}」の Issue が開いているので、新しくは作りません"
    continue
  fi
  runs=$(jq -r --arg workflow "$workflow" '.[] | select(.workflowName == $workflow)
    | "- \(.createdAt)（\(.event)）: \(.conclusion) … [実行ログ](\(.url))"' <<< "$failed")
  body="直近 ${hours} 時間に、\`main\` で動いた「${workflow}」が失敗しました。

${runs}

## すること

1. 実行ログを開き、どこで失敗したかを確かめる
2. 原因を直す。直せたら、この Issue を閉じる

この後、同じワークフローはまだ成功していません。\`startup_failure\` は、ジョブが1つも動く前に止まった失敗です。使ってよい Action の一覧（Settings > Actions > General）への登録漏れか、ワークフローの書き方の誤りが多いです。

---
\`report-failures.yml\` が、毎日1回調べて作った Issue です。この Issue が開いている間は、同じワークフローの失敗で新しい Issue は作りません。

AI に実装させる Issue ではありません。「Issue_Workflows実行依頼」ラベルは付けないでください。"
  gh issue create --title "$title" --body "$body" --assignee "$GITHUB_REPOSITORY_OWNER"
done < <(jq -r '[.[].workflowName] | unique | .[]' <<< "$failed")
