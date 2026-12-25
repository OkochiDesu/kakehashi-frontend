#!/usr/bin/env bash
# 影響レベル小の PR を、人間の承認なしでマージする。
#
# 目的
#   文書の直しのような影響の小さい PR まで人間が確かめると、大事な PR を確かめる時間が減る。
#   間違えても取り消せる PR だけを AI に任せ、1つでも取り消されたら全体を止めて、任せ続けてよいかを人間が決められるようにする。
#
# 全体の流れ
#
#   きっかけ: pr-ready.yml の merge ジョブ。ラベルを付け終わり、「PR_影響小」の PR があるとき
#     1. 「PR_確認待ち」と「PR_影響小」の両方が付いた、main 向けの PR を集める。なければ終わる
#     2. 自動でマージした PR（ラベル AUTO_LABEL）が、1つでも取り消されていれば、何もマージせずに終わる
#          - GitHub の「Revert」で作った PR が、開いているか、マージされた
#          - git revert のコミットが main にある
#     3. PR ごとに、ラベルを信じずに条件を調べ直す
#          - 確認不要の条件                                  … check-review-needed.sh
#          - 今の版で、CI（check）と、人間の作業の検査（human-tasks）が成功している
#          - 解決していない会話がない
#     4. 調べた版のままなら、マージ専用の App でマージし、取り消し方をコメントする。
#        失敗が返ったときは、マージされていないと確かめられたときだけ、目印のラベルを外す
#   結果: PR ごとに、マージしたか、しない理由を表示する。GitHub からの読み取りか、マージに失敗したら、終了コード 1
#
# 使い方: bash .github/scripts/pr-impact/merge-small-prs.sh
# 使う環境変数: GH_TOKEN（読み取り、ラベル、コメント）、MERGE_TOKEN（マージだけに使う App のトークン）、GH_REPO、
#               READY_LABEL、SKIP_LABEL、AUTO_LABEL、REVIEWER、MAX_REVIEWS
#
# 前提
#   - main の履歴をすべて取得したリポジトリの、一番上のフォルダで動かす
#   - 取り消しの後に再開するときは、人間が、取り消した PR から AUTO_LABEL を外す
#   - 使い方と準備は docs/workflows/auto-merge.md、理由は docs/adr/infra-0026-auto-merge.md
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
failed=0

# 自動でマージした後に取り消された PR の番号を、1行に1つずつ書く
list_reverted() {
  local merged all number merge commits reverted
  # 上限より古い PR の取り消しは見つけられず、止めていたものが動き出すので、多めに読む
  all=$(gh pr list --state all --limit 1000 --json number,state,body,labels,mergeCommit) || return 1
  merged=$(jq -r --arg label "$AUTO_LABEL" '.[] | select(.state == "MERGED" and any(.labels[]; .name == $label)) | "\(.number) \(.mergeCommit.oid)"' <<< "$all") || return 1
  [ -n "$merged" ] || return 0
  # 履歴が足りないと取り消しを見落とすので、失敗にする
  [ "$(git rev-parse --is-shallow-repository)" = false ] || { echo "::error::main の履歴がすべて取得されていません" >&2; return 1; }
  reverted=$(git log --format=%B HEAD) || return 1
  reverted=$(sed -nE 's/.*This reverts commit ([0-9a-f]{40}).*/\1/p' <<< "$reverted")
  while read -r number merge; do
    if jq -e --arg text "Reverts ${GH_REPO}#${number}" 'any(.[]; .state != "CLOSED" and (.body // "" | test($text + "(?![0-9])")))' <<< "$all" > /dev/null; then
      echo "$number"
      continue
    fi
    # マージのコミットだけでなく、PR の中の1つのコミットの取り消しも見つける
    commits=$(git rev-list "${merge}^1..${merge}") || return 1
    if [ -n "$reverted" ] && grep -qxF "$reverted" <<< "$commits"; then echo "$number"; fi
  done <<< "$merged"
}

# マージしない理由を1つ返す。してよければ何も返さない。読み取りに失敗したら、終了コード 1
blocked_reason() { # blocked_reason <PR の番号> <版>
  local reason name conclusion open
  reason=$(bash "$here/check-review-needed.sh" "$1" "$2") || return 1
  [ -z "$reason" ] || { echo "$reason"; return 0; }
  # main の保護も同じ検査を必須にしているが、保護の設定を間違えたときにもマージしないように、ここでも確かめる
  for name in check human-tasks; do
    conclusion=$(gh api "repos/${GH_REPO}/commits/$2/check-runs?check_name=${name}&per_page=100" \
      --jq '.check_runs | sort_by(.started_at) | last | .conclusion // "なし"') || return 1
    [ "$conclusion" = success ] || { echo "検査「${name}」が成功していない（${conclusion}）"; return 0; }
  done
  # shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
  open=$(gh api graphql --paginate -F owner="${GH_REPO%/*}" -F name="${GH_REPO#*/}" -F number="$1" -f query='
    query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
      repository(owner: $owner, name: $name) { pullRequest(number: $number) {
        reviewThreads(first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { isResolved } }
      } }
    }' | jq -s '[.[].data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved | not)] | length') || return 1
  [ "$open" = 0 ] || echo "解決していない会話がある（${open}件）。人間が「Resolve conversation」を押すと、次の実行でマージする"
}

prs=$(gh pr list --state open --base main --limit 100 --json number,headRefOid,isDraft,isCrossRepository,labels \
  | jq -r --arg ready "$READY_LABEL" --arg skip "$SKIP_LABEL" '.[] | select((.isDraft or .isCrossRepository) | not)
      | select([.labels[].name] | index($ready) and index($skip)) | "\(.number) \(.headRefOid)"')
[ -n "$prs" ] || { echo "自動でマージする PR はありません"; exit 0; }

reverted=$(list_reverted)
if [ -n "$reverted" ]; then
  echo "::warning::自動マージを止めています。取り消された PR: $(sed 's/^/#/' <<< "$reverted" | paste -sd' ')。再開するときは、その PR からラベル「${AUTO_LABEL}」を外してください"
  exit 0
fi

while read -r number sha; do
  if ! reason=$(blocked_reason "$number" "$sha"); then
    echo "::error::#${number}: GitHub から読み取れなかったので、マージしません"
    failed=1
    continue
  fi
  if [ -n "$reason" ]; then echo "#${number}: マージしません（${reason}）"; continue; fi

  # 取り消しを見つける目印なので、マージの前に付ける。後に付けると、途中で止まったときに目印のない PR が残る
  gh pr edit "$number" --add-label "$AUTO_LABEL" || { failed=1; continue; }
  # sha を渡すと、調べた後に push されていれば GitHub が拒否する
  if ! GH_TOKEN="$MERGE_TOKEN" gh api -X PUT "repos/${GH_REPO}/pulls/${number}/merge" -f sha="$sha" -f merge_method=merge --silent; then
    # 通信が切れると、マージできていても失敗が返る。目印を外すと、取り消しても止まらなくなるので、確かめてから外す
    merged=$(gh api "repos/${GH_REPO}/pulls/${number}" --jq .merged) || merged=unknown
  else
    merged=true
  fi
  if [ "$merged" = unknown ]; then
    echo "::error::#${number}: マージできたか確かめられませんでした。PR を開き、マージされていなければ、ラベル「${AUTO_LABEL}」を外してください"
    failed=1
    continue
  elif [ "$merged" != true ]; then
    echo "::error::#${number}: マージできませんでした。上のエラーを確かめてください。App の権限か、main の保護の設定が足りないときは docs/workflows/auto-merge.md の「準備」を見てください"
    gh pr edit "$number" --remove-label "$AUTO_LABEL" || true
    failed=1
    continue
  fi
  echo "::notice::#${number}: マージしました"
  gh pr comment "$number" --body "影響レベル小（文書、テストの追加、ラベルの一覧、ひな形だけ）で、AI レビューの指摘がないため、自動でマージしました。

間違いがあれば、この PR の「Revert」を押してください。取り消しの PR ができた時点で、ほかの PR の自動マージも止まります（[説明](https://github.com/${GH_REPO}/blob/main/docs/workflows/auto-merge.md)）。" || failed=1
done <<< "$prs"
exit "$failed"
