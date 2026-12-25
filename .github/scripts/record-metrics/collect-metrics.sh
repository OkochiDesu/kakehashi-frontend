#!/usr/bin/env bash
# マージされた PR ごとに、AI の作業の評価に使う数字を GitHub から数え、1件を1つのファイルに書く。
#
# 目的
#   AI に任せる範囲を広げてよいかを、感覚で決めると、悪くなっても気づけない。
#   人間の指摘の数や使用量を、PR ごとに同じ数え方で残し、後から比べられるようにする。
#
# 全体の流れ
#
#   きっかけ: record-metrics.yml の collect ジョブ。main への push（マージのたび）、毎日1回、手動の実行
#     1. 直近の DAYS 日にマージされた、kakehashi-ai[bot] の PR を集める
#     2. metrics ブランチに記録済みの PR を除く。RESEND が true なら除かない
#     3. PR ごとに、最初の CI の結果と、Claude を動かしたジョブの使用量を読む。
#        成果物が消えた使用量と、確認が要るかどうかの判定は、metrics ブランチに記録済みのものを使う
#     4. 数えて、1つの JSON にする … summarize-pr.jq
#   結果: OUT に <PR の番号>.json ができる。ステップの出力に count（件数）を書く。
#         番号、数字、時刻、決まった語だけを書く。例外は使用量の transcript で、Claude とのやり取りの文章が暗号化されて入る。
#         開けるのは send ジョブだけで、save ジョブは transcript を除いて残す
#
# 使い方: bash .github/scripts/record-metrics/collect-metrics.sh
# 使う環境変数: GH_TOKEN、GH_REPO、DAYS、RESEND、OUT（出力先のフォルダ）と、GitHub Actions が用意する GITHUB_*
#
# 前提
#   - 使用量は、4つのワークフロー（ai-implement、ai-review、ai-fix、ai-resolve-conflict）が成果物「usage-pr-<番号>」か
#     「usage-issue-<番号>」に残したものを読む。30日で消えるので、それより前の PR では空になる
#   - 検索で読めるのは1,000件まで。超えるときは DAYS を小さくする
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
[[ "$DAYS" =~ ^[0-9]+$ ]] || { echo "::error::日数は、数字で指定してください: $DAYS"; exit 1; }
mkdir -p "$OUT"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 記録済みの番号。ブランチがまだないときだけ、空とみなす（終了コード 2）
saved=""
status=0
git ls-remote --exit-code --heads origin metrics > /dev/null || status=$?
if [ "$status" = 0 ]; then
  git fetch -q --depth=1 origin metrics
  saved=$(git rev-parse FETCH_HEAD)
  git ls-tree --name-only "$saved" prs/ | sed -E 's#^prs/([0-9]+)\.json$#\1#' > "$work/recorded"
elif [ "$status" = 2 ]; then
  : > "$work/recorded"
else
  echo "::error::記録済みの PR を調べられなかったため、中止しました"
  exit 1
fi
if [ "$RESEND" = true ]; then : > "$work/recorded"; fi

# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
query='query($search: String!, $endCursor: String) {
  search(type: ISSUE, query: $search, first: 10, after: $endCursor) {
    pageInfo { hasNextPage endCursor }
    nodes { ... on PullRequest {
      number createdAt mergedAt headRefName author { login } timelineItems(itemTypes: [LABELED_EVENT], first: 100) { nodes { ... on LabeledEvent { label { name } } } }
      closingIssuesReferences(first: 1) { nodes { number createdAt } }
      commits(first: 100) { nodes { commit { message parents { totalCount } author { user { login } name } } } }
      reviews(first: 100) { nodes { databaseId state body author { login } } }
      comments(first: 100) { nodes { databaseId body author { login } } }
      reviewThreads(first: 100) { nodes { comments(first: 50) { nodes { body author { login } } } } }
    } }
  }
}'
since=$(date -u -d "$DAYS days ago" +%F)
gh api graphql --paginate -f query="$query" -f search="repo:$GH_REPO is:pr is:merged author:app/kakehashi-ai merged:>=$since" \
  | jq -c '.data.search.nodes[]' > "$work/prs"

# 成果物の中の usage.json を、1行ずつ出す
usage() { # usage <成果物の名前>
  local id
  gh api --paginate "repos/$GH_REPO/actions/artifacts?name=$1&per_page=100" --jq '.artifacts[] | select(.expired | not) | .id' > "$work/artifacts"
  while IFS= read -r id; do
    gh api "repos/$GH_REPO/actions/artifacts/$id/zip" > "$work/usage.zip"
    unzip -p "$work/usage.zip" usage.json
  done < "$work/artifacts"
}

count=0
while IFS= read -r pr; do
  number=$(jq .number <<< "$pr")
  if grep -qxF "$number" "$work/recorded"; then continue; fi
  branch=$(jq -r '.headRefName | @uri' <<< "$pr")
  gh api "repos/$GH_REPO/actions/workflows/ci.yml/runs?event=pull_request&branch=$branch&per_page=100" > "$work/ci.json"
  # 一覧の conclusion は、やり直すと最後の結果に変わる。最初の結果を数えたいので、1回目のものに戻す
  jq -r '.workflow_runs[] | select(.run_attempt > 1) | .id' "$work/ci.json" > "$work/rerun"
  while IFS= read -r id; do
    first=$(gh api "repos/$GH_REPO/actions/runs/$id/attempts/1" --jq .conclusion)
    jq --argjson id "$id" --arg first "$first" '(.workflow_runs[] | select(.id == $id)).conclusion = $first' "$work/ci.json" > "$work/ci-first.json"
    mv "$work/ci-first.json" "$work/ci.json"
  done < "$work/rerun"
  usage "usage-pr-$number" > "$work/usage"
  # 自動実装は、PR ができる前に動くので、Issue の番号で残っている
  issue=$(jq -r '.headRefName | capture("^ai/issue-(?<n>[0-9]+)-").n // empty' <<< "$pr")
  if [ -n "$issue" ]; then usage "usage-issue-$issue" >> "$work/usage"; fi
  # 成果物は30日で1つずつ消えるので、記録済みの使用量と合わせ、重なりを除く
  echo null > "$work/before"
  if [ -n "$saved" ] && git cat-file -e "$saved:prs/$number.json" 2> /dev/null; then
    git show "$saved:prs/$number.json" > "$work/before"
    jq -c '.usage[]' "$work/before" >> "$work/usage"
  fi
  jq -s 'unique_by([.finished_at, .workflow])[]' "$work/usage" > "$work/usage-all"
  # ラベルの付け方は変わるので、判定は、最初に記録した値を残す。数え直すと、当時と違う値になる
  jq -L "$here/../pr-comments" -f "$here/summarize-pr.jq" --slurpfile ci "$work/ci.json" --slurpfile usage "$work/usage-all" \
    --arg owner "${GITHUB_REPOSITORY_OWNER}" <<< "$pr" \
    | jq --slurpfile before "$work/before" 'if $before[0] then .judged_human_review_needed = $before[0].judged_human_review_needed else . end' > "$OUT/$number.json"
  count=$((count + 1))
done < "$work/prs"

echo "count=$count" >> "$GITHUB_OUTPUT"
echo "数えた PR: ${count}件"
