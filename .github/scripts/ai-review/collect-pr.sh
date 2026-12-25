#!/usr/bin/env bash
# レビュー役の Claude が読む材料を、.ai/review/ に集める。
#
# 目的
#   レビュー役には gh も git も使わせないので、差分や前回の指摘を自分では調べられない。
#   必要なものを先にファイルにして渡し、読むだけでレビューできるようにする。
#
# 全体の流れ
#
#   きっかけ: ai-review.yml の review ジョブ。Claude が動く前
#     1. PR と、PR が閉じる Issue の、タイトルと本文と、持ち主が PR の会話欄、レビュー、行へのコメントで頼んだことを書く … request.md
#     2. main からの差分を書く                              … changes.diff
#     3. 前にレビューしていれば、その後の差分と、前の指摘と返信を書く … since-last-review.diff、previous.md
#        手動の実行では、その後の差分は書かない。前に見落とした問題も見つけられるように、PR 全体を見直させるため
#   結果: main からの差分を、publish ジョブに渡すために $RUNNER_TEMP/handoff/ にも書く
#
# 使い方: bash .github/scripts/ai-review/collect-pr.sh
# 使う環境変数: GH_TOKEN、GH_REPO、PR_NUMBER、HEAD_SHA、REVIEWER と、GitHub Actions が用意する GITHUB_* と RUNNER_TEMP
#
# 前提
#   - PR の版を pr/ に、すべての履歴付きで取得しておく
set -euo pipefail

out=.ai/review
mkdir -p "$out" "$RUNNER_TEMP/handoff"

gh pr view "$PR_NUMBER" --json title,body,closingIssuesReferences > "$RUNNER_TEMP/pr.json"
jq -r '"# PR: " + .title + "\n\n" + .body' "$RUNNER_TEMP/pr.json" > "$out/request.md"
while IFS= read -r issue; do
  gh issue view "$issue" --json number,title,body \
    | jq -r '"\n---\n# この PR が閉じる Issue #\(.number): " + .title + "\n\n" + .body' >> "$out/request.md"
done < <(jq -r '.closingIssuesReferences[].number' "$RUNNER_TEMP/pr.json")

# 持ち主が PR の会話欄やレビューで頼んだ変更も、依頼に含める。
# 渡さないと、その変更を「頼まれていない変更」と指摘し、自動修正が頼みを取り消してしまう（kakehashi-backend#71）
owner="${GH_REPO%/*}"
{
  gh api --paginate "repos/${GH_REPO}/issues/${PR_NUMBER}/comments?per_page=100" \
    | jq -s --arg owner "$owner" '[add[] | select(.user.login == $owner)
        | select(.body // "" | startswith("Claude Code からの返信です。") | not) | {place: "会話欄", body}]'
  gh api --paginate "repos/${GH_REPO}/pulls/${PR_NUMBER}/reviews?per_page=100" \
    | jq -s --arg owner "$owner" '[add[] | select(.user.login == $owner) | {place: "レビューの本文", body}]'
  gh api --paginate "repos/${GH_REPO}/pulls/${PR_NUMBER}/comments?per_page=100" \
    | jq -s --arg owner "$owner" '[add[] | select(.user.login == $owner)
        | select(.body // "" | startswith("Claude Code からの返信です。") | not)
        | {place: "\(.path):\(.line // .original_line // "?")", body}]'
} | jq -rs 'add | map(select(.body // "" | test("\\S")))
    | if length == 0 then empty else
        "\n---\n# 持ち主がこの PR で頼んだこと（対応済みのものも含む）\n\n"
        + (map("## \(.place)\n\n\(.body)\n") | join("\n"))
      end' >> "$out/request.md"

# PR の中の設定で差分の出し方を変えられないようにする
diff_pr() { git -C pr -c core.quotePath=false diff --no-ext-diff --no-textconv --no-color --no-renames "$@"; }
base=$(git -C pr merge-base origin/main "$HEAD_SHA")
diff_pr "$base" "$HEAD_SHA" > "$out/changes.diff"
cp "$out/changes.diff" "$RUNNER_TEMP/handoff/changes.diff"

last=$(gh api --paginate "repos/${GH_REPO}/pulls/${PR_NUMBER}/reviews?per_page=100" \
  | jq -rs --arg reviewer "$REVIEWER" '[add[] | select(.user.login == $reviewer) | .commit_id] | last // ""')
if [ -n "$last" ]; then
  # 履歴が書き換えられていると、前の版は残っていないことがある
  if [ "$GITHUB_EVENT_NAME" != workflow_dispatch ] && git -C pr merge-base --is-ancestor "$last" "$HEAD_SHA" 2> /dev/null; then
    diff_pr "$last" "$HEAD_SHA" > "$out/since-last-review.diff"
  fi
  gh api --paginate "repos/${GH_REPO}/pulls/${PR_NUMBER}/comments?per_page=100" \
    | jq -rs '
        add as $all
        | $all[] | select(.in_reply_to_id == null) | . as $first
        | "## \(.path):\(.line // .original_line // "?")（\(.user.login)）\n\n\(.body)\n"
          + ([$all[] | select(.in_reply_to_id == $first.id) | "\n返信（\(.user.login)）: \(.body)\n"] | join(""))' \
    > "$out/previous.md"
  [ -s "$out/previous.md" ] || echo "前のレビューでは、指摘がありませんでした。" > "$out/previous.md"
fi
ls -l "$out"
