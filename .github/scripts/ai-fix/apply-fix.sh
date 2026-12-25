#!/usr/bin/env bash
# Claude が直した変更を PR のブランチに push し、指摘に1件ずつ返信する。
#
# 目的
#   Claude に書き込みの権限を渡すと、指摘や差分に紛れた悪意のある指示で、リポジトリを書き換えられるおそれがある。
#   push と返信を、決まった処理だけを行うこのスクリプトに任せる。返信の宛先も、Claude には決めさせない。
#
# 全体の流れ
#
#   きっかけ: ai-fix.yml の publish ジョブ。fix ジョブの成果物を受け取った後
#     1. トークンや秘密鍵の形をした文字列があれば、公開せずに止める
#     2. 直している間に新しい push があれば止める
#     3. 変更があれば、Claude に変えさせないファイルを含まないことを確かめ、PR の版に重ねてコミットし、push する
#        CI の失敗を直したときは、検査をゆるめていないように、設定のファイルを1つも含まないことを確かめる … scripts/config-files/filter-config-files.sh
#     4. 指摘に1件ずつ返信する。直した AI の指摘は解決済みにする。人間が書き込んだ指摘は、人間が解決する
#        レビューの本文と PR のコメントへの返信には、どれへの返信かを示す HTML コメントを付ける。select-findings.sh が返信済みかを調べるのに使う
#        CI の失敗への返信には、CI の実行の番号の HTML コメントを付ける。select-findings.sh が直した回数を数えるのに使う
#        CI の失敗を直さなかったとき（push する変更がない）は、ラベル CI_LABEL を付ける。CI は動き直さず、人間が直すため
#   結果: 返信できなかった指摘があれば、残りに返信した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-fix/apply-fix.sh
# 使う環境変数: GH_TOKEN、GH_REPO、PR_NUMBER、HEAD_SHA、HEAD_BRANCH、CI_LABEL（CI の失敗を直さなかったときのラベル）と、
#               GitHub Actions が用意する RUNNER_TEMP
#
# 前提
#   - 書き込みの権限を持つので、main から取り出したこのファイルだけを実行し、PR の版は作業フォルダに展開しない
set -euo pipefail

handoff="$RUNNER_TEMP/handoff"
findings="$RUNNER_TEMP/findings/findings.json"
result="$handoff/result.json"
patch="$handoff/changes.patch"

status=0
grep -rqaE 'sk-ant-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9_]{20}|github_pat_[A-Za-z0-9_]{20}|-----BEGIN [A-Z ]*PRIVATE KEY-----' "$handoff" || status=$?
if [ "$status" != 1 ]; then
  echo "::error::成果物に、トークンや秘密鍵のような文字列が含まれているか、調べられなかったため、中止しました"
  exit 1
fi

if [ "$(gh pr view "$PR_NUMBER" --json headRefOid --jq .headRefOid)" != "$HEAD_SHA" ]; then
  echo "::error::直している間に新しい push があったため、中止しました"
  exit 1
fi

commit=""
if [ -s "$patch" ]; then
  git fetch -q --depth=1 origin "$HEAD_SHA"
  # 専用のインデックスで組み立て、作業フォルダ（main）には触らない
  export GIT_INDEX_FILE="$RUNNER_TEMP/fix-index"
  git read-tree "$HEAD_SHA"
  git apply --cached "$patch"
  tree=$(git write-tree)
  unset GIT_INDEX_FILE

  changed=$(git -c core.quotePath=false diff-tree -r --no-renames --name-only "$HEAD_SHA" "$tree")
  kind=human-only
  if jq -e 'any(.[]; .kind == "ci")' "$findings" > /dev/null; then kind=config; fi
  refused=$(bash "$(dirname "$0")/../config-files/filter-config-files.sh" "$kind" <<< "$changed" | paste -sd' ')
  if [ -n "$refused" ]; then
    echo "::error::AI に変更させないファイルの変更が含まれているため、中止しました: $refused"
    exit 1
  fi

  if [ -n "$changed" ]; then
    git config user.name "kakehashi-ai[bot]"
    git config user.email "370975753+kakehashi-ai[bot]@users.noreply.github.com"
    # 種類は決めた語だけを使う（意味は docs/rules/commit-message.md）。内容は1行にし、「Closes #1」や「@名前」が働かないように記号を除く
    message=$(jq -r '
      (if .commit_type | IN("feat", "fix", "refactor", "test", "docs", "ci", "build", "chore") then .commit_type else "fix" end)
      + ": " + (.commit_message | gsub("[\\s#@]+"; " ") | gsub("^ | $"; "") | if . == "" then "レビューの指摘に対応する" else .[:80] end)' "$result")
    commit=$(git commit-tree "$tree" -p "$HEAD_SHA" -m "$message")
    git push -q origin "$commit:refs/heads/$HEAD_BRANCH"
    echo "push しました: $commit"
  fi
fi

# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
resolve() { # resolve <指摘の ID> <集めたときのコメントの数>
  local now
  now=$(gh api graphql -f query='query($id: ID!) { node(id: $id) { ... on PullRequestReviewThread { comments(first: 1) { totalCount } } } }' \
    -f id="$1" --jq .data.node.comments.totalCount) || return 1
  # 増えたのが今の返信だけでなければ、直している間に誰かが書き足している。人間が確かめられるように残す
  if [ "$now" != "$(($2 + 1))" ]; then
    echo "::notice::直している間にコメントが増えたため、解決済みにしません: $1"
    return 0
  fi
  gh api graphql --silent -f query='mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { id } } }' -f id="$1"
}

failed=0
while IFS= read -r finding; do
  id=$(jq .id <<< "$finding")
  action=$(jq -r --argjson id "$id" '[.replies[] | select(.id == $id)][0].action // "none"' "$result")
  case "$action" in
    fixed) if [ -n "$commit" ]; then head="**対応しました**（${commit:0:7}）。"; else head="**ファイルの変更はありません。**"; fi ;;
    declined) head="**対応していません。**" ;;
    replied) head="**ファイルの変更はありません。**" ;;
    question) head="**確認させてください。** 決まったら、この指摘に返信してください。" ;;
    *) head="**この指摘に対応したか、確かめられませんでした。** 変更を見て確かめてください。" ;;
  esac
  body=$(jq -r --argjson id "$id" --arg head "$head" '
    # 「@名前」で無関係の人に通知しないように、間に見えない文字を入れる
    def safe: gsub("(?<a>^|[^A-Za-z0-9_/`.-])@(?<b>[A-Za-z0-9])"; "\(.a)@\u200b\(.b)");
    $head + (([.replies[] | select(.id == $id)][0].body // "") | if . == "" then "" else "\n\n" + safe end)' "$result")

  if [ "$(jq -r .kind <<< "$finding")" = thread ]; then
    comment=$(jq .comment <<< "$finding")
    gh api --method POST "repos/${GH_REPO}/pulls/${PR_NUMBER}/comments/${comment}/replies" -f body="$body" --silent || { failed=1; continue; }
    if [ "$action" = fixed ] && [ -n "$commit" ] && [ "$(jq .human <<< "$finding")" = false ]; then
      resolve "$(jq -r .node <<< "$finding")" "$(jq .seen <<< "$finding")" \
        || echo "::warning::指摘 ${id} を解決済みにできませんでした。PR の画面で解決してください"
    fi
  elif [ "$(jq -r .kind <<< "$finding")" = ci ]; then
    run=$(jq .run <<< "$finding")
    printf '[CI の失敗](%s/%s/actions/runs/%s)への対応です。\n\n%s\n\n<!-- ai-fix:ci-%s -->\n' "${GITHUB_SERVER_URL:-https://github.com}" "$GH_REPO" "$run" "$body" "$run" > "$RUNNER_TEMP/reply.md"
    gh pr comment "$PR_NUMBER" --body-file "$RUNNER_TEMP/reply.md" || failed=1
    # push しないと CI は動き直さず、失敗のまま残る。人間が PR の一覧から探せるように、ラベルを付ける
    if [ -z "$commit" ]; then gh pr edit "$PR_NUMBER" --add-label "$CI_LABEL" || failed=1; fi
  elif [ "$(jq -r .kind <<< "$finding")" = comment ]; then
    comment=$(jq .comment <<< "$finding")
    printf '[コメント](#issuecomment-%s)への返信です。\n\n%s\n\n<!-- ai-fix:comment-%s -->\n' "$comment" "$body" "$comment" > "$RUNNER_TEMP/reply.md"
    gh pr comment "$PR_NUMBER" --body-file "$RUNNER_TEMP/reply.md" || failed=1
  else
    review=$(jq .review <<< "$finding")
    printf '[レビューの本文](#pullrequestreview-%s)への返信です。\n\n%s\n\n<!-- ai-fix:review-%s -->\n' "$review" "$body" "$review" > "$RUNNER_TEMP/reply.md"
    gh pr comment "$PR_NUMBER" --body-file "$RUNNER_TEMP/reply.md" || failed=1
  fi
done < <(jq -c '.[]' "$findings")

if [ "$failed" = 1 ]; then echo "::error::返信できなかった指摘があります"; fi
exit "$failed"
