#!/usr/bin/env bash
# 1つの PR について、人間の確認が要るかどうかを判定する。
#
# 目的
#   ラベルを付けるときと、自動でマージする直前の、2回判定する。条件を1か所に書き、2回の判定が食い違わないようにする。
#
# 全体の流れ
#
#   きっかけ: pr-ready/update-pr-ready.sh と merge-small-prs.sh
#     次をすべて満たすときだけ確認が要らない。1つでも外れれば、確認が要る
#       - kakehashi-ai が作った PR で、最新の版が、渡された版と同じ
#       - 変えたファイルが、すべて影響レベル小             … list-files-to-review.sh
#       - AI レビューが MAX_REVIEWS 回以内（手動の実行も数える）で、今の版の最後のレビューが「指摘なし」
#       - 人間のコメントも、変更を求めるレビューもない
#       - 解決していない会話がなく、今の版の「マージ前に人間がすること」の検査（human-tasks）が失敗していない。
#         どちらも人間の操作を待つので、確認が要る PR として知らせる
#   結果: 確認が要るなら、理由を1行書く。要らないなら何も書かない。GitHub から読み取れなければ、終了コード 1
#
# 使い方: bash .github/scripts/pr-impact/check-review-needed.sh <PR の番号> <版（コミットの ID）>
# 使う環境変数: GH_TOKEN、GH_REPO、REVIEWER（レビュー役の bot の名前）、MAX_REVIEWS
#
# 前提
#   - 「指摘なし」は、レビューの本文の1行目で見分ける。1行目は、Claude ではなく ai-review/post-review.sh が書く
#   - 判定の理由は docs/adr/infra-0023-pr-impact.md
set -euo pipefail

number="$1" sha="$2"
owner="${GH_REPO%/*}"

pr=$(gh api "repos/${GH_REPO}/pulls/${number}")
[ "$(jq -r .user.login <<< "$pr")" = "kakehashi-ai[bot]" ] || { echo "kakehashi-ai が作った PR ではない"; exit 0; }
[ "$(jq -r .head.sha <<< "$pr")" = "$sha" ] || { echo "判定の途中で push された"; exit 0; }

files=$(bash "$(dirname "$0")/list-files-to-review.sh" "$number")
if [ -n "$files" ]; then
  level=中
  if grep -q '^大 ' <<< "$files"; then level=大; fi
  first=$(grep -m1 "^${level} " <<< "$files")
  echo "影響レベル${level}: ${first#* } など、人間が確かめるファイルが$(wc -l <<< "$files" | tr -d ' ')件ある"
  exit 0
fi

reviews=$(gh api --paginate "repos/${GH_REPO}/pulls/${number}/reviews?per_page=100" | jq -s '[add[]?]')
result=$(jq -r --arg reviewer "$REVIEWER" --arg sha "$sha" --argjson max "$MAX_REVIEWS" '
  [.[] | select(.user.login == $reviewer)] | sort_by(.submitted_at) | last as $last
  | if length == 0 or $last.commit_id != $sha then "今の版の AI レビューがない"
    elif length > $max then "AI レビューが\($max)回で終わらなかった"
    elif ($last.body // "" | split("\n")[0] | test("^## AI レビュー（[^）]*）: 指摘なし\\r?$") | not) then "AI レビューの指摘がある"
    else "" end' <<< "$reviews")
[ -z "$result" ] || { echo "$result"; exit 0; }

# 人間のアカウントで投稿した Claude の返信は、人間のコメントに数えない（CLAUDE.md の「GitHub での名前」）
comments=$(gh api --paginate "repos/${GH_REPO}/issues/${number}/comments?per_page=100")
threads=$(gh api --paginate "repos/${GH_REPO}/pulls/${number}/comments?per_page=100")
humans=$(printf '%s\n' "$reviews" "$comments" "$threads" \
  | jq -s --arg owner "$owner" '[add[]? | select(.user.type == "User" and (.state == "CHANGES_REQUESTED" or (.body // "" | test("\\S"))))
      | select((.user.login == $owner and (.body // "" | startswith("Claude Code からの返信です。"))) | not)] | length')
[ "$humans" = 0 ] || { echo "人間のコメントがある（${humans}件）"; exit 0; }

# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
open=$(gh api graphql --paginate -F owner="${GH_REPO%/*}" -F name="${GH_REPO#*/}" -F number="$number" -f query='
    query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
      repository(owner: $owner, name: $name) { pullRequest(number: $number) {
        reviewThreads(first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { isResolved } }
      } }
    }' | jq -s '[.[].data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved | not)] | length')
[ "$open" = 0 ] || { echo "解決していない会話がある（${open}件）。内容を確かめて「Resolve conversation」を押す"; exit 0; }

# 結果がまだないだけなら、人間を待たせない。マージの直前に、成功したことを確かめる（merge-small-prs.sh）
tasks=$(gh api "repos/${GH_REPO}/commits/${sha}/check-runs?check_name=human-tasks&per_page=100" \
  --jq '.check_runs | sort_by(.started_at) | last | .conclusion // "なし"')
[ "$tasks" != failure ] || echo "PR の本文の「マージ前に人間がすること」が残っている"

