#!/usr/bin/env bash
# 開いている PR を調べ、CI と AI の作業が終わった版に、ラベル「PR_確認待ち」（人間が見る）か「PR_確認不要」（自動マージの対象）のどちらかを付ける。
#
# 目的
#   人間は、CI が成功し、AI レビューと指摘への対応が終わった版だけをレビューしたい。
#   それを PR ごとに自分で確かめるのは手間で、壊れた版や、AI がまだ直している版を見てしまう。
#   ラベルで、今レビューする PR だけを探せるようにする。影響の小さい PR は人間が見ずにマージするので、別のラベルにする。
#
# 全体の流れ
#
#   きっかけ: pr-ready.yml。PR の状態が変わるきっかけ（push、CI、AI レビュー、自動修正、レビューの送信、コメント）のたび
#     1. 開いている、main 向けの、このリポジトリのブランチの PR を集める
#     2. PR ごとに、次をすべて満たすか調べる
#          - 下書きではない
#          - main と競合していない（GitHub が計算し終えていないときは、競合していないとみなす。pr-conflict-scan.yml の終了で調べ直す）
#          - 今の版で、CI（ci.yml のジョブ「check」）が成功している
#          - 今の版の AI レビューが終わっている。今の版をレビュー済みか、自動のレビューが上限（MAX_REVIEWS）に達した PR。
#            Dependabot の PR は、AI レビューが動かないので待たない
#          - AI レビューの指摘に、すべて返信が付いている。行への指摘は、解決済みか、最後に Claude の返信があるもの。
#            レビューの本文の「差分にない行への指摘」は、返信済みを示す HTML コメント（<!-- ai-fix:review-<番号> -->）があるもの。
#            Claude の返信は、kakehashi-ai の投稿か、持ち主のアカウントで「Claude Code からの返信です。」から始まる投稿
#     3. 満たせば、人間の確認が要るかを判定し、どちらかのラベルを付ける。満たさなければ両方外す … pr-impact/check-review-needed.sh
#     4. 「PR_確認不要」の PR が1つでもあれば、ステップの出力 found を true にする。マージするジョブを動かすかを決めるため
#   結果: PR ごとに、付けた、外した、そのままのどれかと、満たさない理由を表示する。GitHub からの読み取りか書き込みに失敗したら、終了コード 1。読み取れなかった PR のラベルは変えない。判定だけを読み取れなければ、「PR_確認待ち」にする
#
# 使い方: bash .github/scripts/pr-ready/update-pr-ready.sh
# 使う環境変数: GH_TOKEN、GH_REPO、READY_LABEL（人間が見る）、SKIP_LABEL（人間が見なくてよい）、GITHUB_OUTPUT、REVIEWER（レビュー役の bot の名前）、
#               MAX_REVIEWS（自動レビューの上限）、MANUAL_MARKER（手動の実行のレビューの本文の最後にある HTML コメント）
#
# 前提
#   - REVIEWER、MAX_REVIEWS、MANUAL_MARKER は ai-review.yml と同じ値にする（食い違いは test-pr-ready.sh が見つける）
#   - Dependabot の PR を見分ける条件は、ai-review の select-pr.sh と同じにする
#   - 毎回すべての PR を調べ直す。きっかけのワークフローからは、どの PR のことかが分からないことがあるため
set -euo pipefail

owner="${GH_REPO%/*}"
found=false
failed=0

# 満たさない理由を1つ返す。満たすときは何も返さない。GitHub からの読み取りに失敗したら、終了コード 1
# コマンド置換の中では set -e が効かないので、読み取りのたびに失敗を確かめる
not_ready_reason() { # not_ready_reason <PR の JSON>
  local pr="$1" number sha check reviews threads
  number=$(jq -r .number <<< "$pr")
  sha=$(jq -r .headRefOid <<< "$pr")
  [ "$(jq -r .isDraft <<< "$pr")" = false ] || { echo "下書き"; return 0; }
  # 競合しているとマージできないので、AI か人間が解消するまで待つ
  [ "$(jq -r '.mergeable // ""' <<< "$pr")" != CONFLICTING ] || { echo "main と競合している"; return 0; }

  # 同じ版で CI をやり直したときは、最後に始まった実行の結果を使う
  check=$(gh api "repos/${GH_REPO}/commits/${sha}/check-runs?check_name=check&per_page=100" \
    --jq '.check_runs | sort_by(.started_at) | last | .conclusion // "なし"') || return 1
  [ "$check" = success ] || { echo "CI が成功していない（${check}）"; return 0; }

  reviews=$(gh api --paginate "repos/${GH_REPO}/pulls/${number}/reviews?per_page=100" \
    | jq -s --arg reviewer "$REVIEWER" '[add[] | select(.user.login == $reviewer)]') || return 1
  # Dependabot の PR は、ai-review の select-pr.sh がレビューしないので、AI レビューを待たない
  if [[ "$(jq -r '.author.login // ""' <<< "$pr")" != *dependabot* ]] \
    && [ "$(jq --arg sha "$sha" 'any(.[]; .commit_id == $sha)' <<< "$reviews")" != true ]; then
    local count
    count=$(jq --arg marker "$MANUAL_MARKER" '[.[] | select(.body // "" | endswith($marker) | not)] | length' <<< "$reviews")
    [ "$count" -ge "$MAX_REVIEWS" ] || { echo "AI レビューが終わっていない"; return 0; }
  fi

  # shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
  threads=$(gh api graphql --paginate -F owner="$owner" -F name="${GH_REPO#*/}" -F number="$number" -f query='
    query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
      repository(owner: $owner, name: $name) { pullRequest(number: $number) {
        reviewThreads(first: 50, after: $endCursor) {
          pageInfo { hasNextPage endCursor }
          nodes { isResolved comments(first: 100) { nodes { author { login __typename } body } } }
        }
      } }
    }' | jq -s '[.[].data.repository.pullRequest.reviewThreads.nodes[]]') || return 1
  # 返信は、kakehashi-ai か、人間のアカウントで投稿した Claude の返信（CLAUDE.md の「GitHub での名前」）
  local bot="${REVIEWER%\[bot\]}" open_threads
  open_threads=$(jq --arg bot "$bot" --arg owner "$owner" '[.[] | select((.isResolved | not)
      and .comments.nodes[0].author.login == $bot and .comments.nodes[0].author.__typename == "Bot"
      and (.comments.nodes[-1] | ((.author.login == "kakehashi-ai" and .author.__typename == "Bot")
        or (.author.login == $owner and .author.__typename == "User" and (.body // "" | startswith("Claude Code からの返信です。")))) | not))] | length' <<< "$threads")
  [ "$open_threads" = 0 ] || { echo "返信していない AI の行への指摘がある（${open_threads}件）"; return 0; }

  local open_bodies
  open_bodies=$(gh api --paginate "repos/${GH_REPO}/issues/${number}/comments?per_page=100" | jq -s --arg owner "$owner" --argjson reviews "$reviews" '
    [add[] | select((.user.login == "kakehashi-ai[bot]" and .user.type == "Bot")
        or (.user.login == $owner and .user.type == "User" and (.body // "" | startswith("Claude Code からの返信です。"))))
      | .body // "" | scan("<!-- ai-fix:review-([0-9]+) -->")[0]] as $answered
    | [$reviews[] | select(.body // "" | contains("### 差分にない行への指摘")) | select((.id | tostring) as $id | $answered | index($id) | not)]
    | length') || return 1
  [ "$open_bodies" = 0 ] || { echo "返信していない AI のレビューの本文の指摘がある（${open_bodies}件）"; return 0; }
}

has_label() { jq -e --arg label "$2" 'any(.labels[]; .name == $label)' <<< "$1" > /dev/null; } # has_label <PR の JSON> <ラベル>

prs=$(gh pr list --state open --base main --limit 100 --json number,author,headRefName,headRefOid,isDraft,isCrossRepository,labels,mergeable \
  | jq -c '.[] | select(.isCrossRepository | not)')
while IFS= read -r pr; do
  [ -n "$pr" ] || continue
  number=$(jq -r .number <<< "$pr")
  if ! reason=$(not_ready_reason "$pr"); then
    # 読み取れないまま外すと、人間は AI の作業中だと思って待ち続けるので、ラベルは変えない
    echo "::error::#${number}: GitHub から読み取れなかったので、ラベルを変えません"
    failed=1
    continue
  fi
  want=""
  if [ -z "$reason" ]; then
    if ! needed=$(bash "$(dirname "$0")/../pr-impact/check-review-needed.sh" "$number" "$(jq -r .headRefOid <<< "$pr")"); then
      echo "::error::#${number}: 確認が要るかを GitHub から読み取れなかったので、人間が見る PR にします"
      needed="判定できない"
      failed=1
    fi
    if [ -n "$needed" ]; then want="$READY_LABEL" reason="人間が見る: ${needed}"; else want="$SKIP_LABEL" reason="人間の確認は要らない"; fi
  fi
  # 外す方を先にして、2つが同時に付いている時間を作らない
  changed=false
  for label in "$READY_LABEL" "$SKIP_LABEL"; do
    if [ "$label" = "$want" ] || ! has_label "$pr" "$label"; then continue; fi
    changed=true
    gh pr edit "$number" --remove-label "$label" || failed=1
  done
  if [ -n "$want" ] && ! has_label "$pr" "$want"; then
    changed=true
    gh pr edit "$number" --add-label "$want" || { failed=1; continue; }
  fi
  [ "$want" != "$SKIP_LABEL" ] || found=true
  echo "#${number}: ${want:-ラベルなし}（${reason}。変更: ${changed}）"
done <<< "$prs"
echo "found=${found}" >> "$GITHUB_OUTPUT"

if [ "$failed" = 1 ]; then echo "::error::ラベルを付け外しできなかった PR か、GitHub から読み取れなかった PR があります。実行ログの「Re-run jobs」でやり直してください"; fi
exit "$failed"
