#!/usr/bin/env bash
# PR の行への指摘を、やり取りと一緒に、すべて読み取る。
#
# 目的
#   指摘が解決済みかは、gh の普通の命令では読めず、GraphQL で何回かに分けて読む必要がある。
#   3つのスクリプトが同じ読み方をするので、1か所に書く。
#
# 使い方: bash .github/scripts/pr-comments/list-threads.sh <PR の番号>
# 使う環境変数: GH_TOKEN、GH_REPO
#
# 前提
#   - 標準出力に、JSON の配列を書く。読み取れなければ、終了コード 1
#   - 1つの指摘について、やり取りは最初の100件まで読む
set -euo pipefail

# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
gh api graphql --paginate -f owner="${GH_REPO%/*}" -f name="${GH_REPO#*/}" -F number="$1" -f query='
  query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
    repository(owner: $owner, name: $name) { pullRequest(number: $number) {
      reviewThreads(first: 50, after: $endCursor) {
        pageInfo { hasNextPage endCursor }
        nodes { id isResolved path line originalLine
          comments(first: 100) { nodes { databaseId body author { login __typename } } } }
      }
    } }
  }' | jq -s '[.[].data.repository.pullRequest.reviewThreads.nodes[]]'
