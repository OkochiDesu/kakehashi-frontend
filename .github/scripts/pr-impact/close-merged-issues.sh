#!/usr/bin/env bash
# 自動でマージした PR の、元の Issue を閉じる。
#
# 目的
#   マージ専用の App は Issue の権限を持たないので、GitHub は元の Issue を自動では閉じない。
#   開いたままだと、毎日の改善が次の日から始まらない。
#
# 全体の流れ
#
#   きっかけ: pr-ready.yml の close-issues ジョブ。マージする PR がないときも動く
#     1. ラベル AUTO_LABEL が付いた、マージ済みの PR を、最近変わった順に50件読む
#     2. PR の本文の「Closes #番号」で結び付いた、このリポジトリの開いている Issue を閉じる。人間が開き直した Issue は閉じない
#   結果: 読み取りか、閉じるのに失敗したら、終了コード 1。残った Issue は、次の実行で閉じる
#
# 使い方: bash .github/scripts/pr-impact/close-merged-issues.sh
# 使う環境変数: GH_TOKEN、GH_REPO、AUTO_LABEL
set -euo pipefail

failed=0
# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
issues=$(gh api graphql -F owner="${GH_REPO%/*}" -F name="${GH_REPO#*/}" -F label="$AUTO_LABEL" -f query='
  query($owner: String!, $name: String!, $label: String!) {
    repository(owner: $owner, name: $name) {
      pullRequests(states: MERGED, labels: [$label], first: 50, orderBy: {field: UPDATED_AT, direction: DESC}) {
        nodes { closingIssuesReferences(first: 20) { nodes { number state stateReason repository { nameWithOwner } } } }
      }
    }
  }' | jq -r --arg repo "$GH_REPO" '[.data.repository.pullRequests.nodes[].closingIssuesReferences.nodes[]
    | select(.state == "OPEN" and .stateReason != "REOPENED" and .repository.nameWithOwner == $repo) | .number] | unique[]')
[ -n "$issues" ] || { echo "閉じる Issue はありません"; exit 0; }
for issue in $issues; do
  if gh issue close "$issue" --reason completed; then
    echo "#${issue}: 閉じました"
  else
    echo "::error::#${issue}: 閉じられませんでした。次の実行でもう一度閉じます"
    failed=1
  fi
done
exit "$failed"
