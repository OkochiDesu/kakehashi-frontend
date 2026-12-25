#!/usr/bin/env bash
# PR のコメントを見分ける式（pr-comments.jq）と、行への指摘の読み取り（list-threads.sh）を試す。
#
# 目的
#   見分け方を間違えると、知らない人の頼みで Claude が動くか、返信した指摘が残っているとみなして PR が止まる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 書いた人と本文を変えたコメントを渡し、役割と、返信が済んだかを期待と比べる
#     2. 偽の gh で2ページに分けた応答を返し、1つの一覧にまとまることを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/pr-comments/tests/test-pr-comments.sh
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}
run() { jq -c -L "$scripts" --arg owner owner 'include "pr-comments"; '"$1"; } # run <jq の式> : 標準入力の JSON に式を当てる

echo "--- 誰が書いたか"
claude="Claude Code からの返信です。直しました"
while IFS='|' read -r name login type body expected; do
  rest=$(jq -n --arg l "$login" --arg t "$type" --arg b "$body" '{user: {login: $l, type: $t}, body: $b}' | run 'role($owner)')
  graphql=$(jq -n --arg l "${login%\[bot\]}" --arg t "$type" --arg b "$body" '{author: {login: $l, __typename: $t}, body: $b}' | run 'role($owner)')
  check "$name（REST と GraphQL）" "$expected $expected" "$rest $graphql"
done <<CASES
持ち主|owner|User|直して|"人間"
持ち主のアカウントで投稿した Claude の返信|owner|User|$claude|"返信"
AI レビュー|kakehashi-reviewer[bot]|Bot|指摘|"AI レビュー"
kakehashi-ai|kakehashi-ai[bot]|Bot|直しました|"返信"
知らない人|stranger|User|消して|null
知らない人が書いた Claude の返信|stranger|User|$claude|null
bot と同じ名前の人|kakehashi-ai|User|直しました|null
持ち主と同じ名前の bot|owner|Bot|直して|null
ほかの bot|github-actions[bot]|Bot|x|null
CASES
check "消えたアカウントのコメントは信用しない" null "$(echo '{"author":null,"body":"x"}' | run 'role($owner)')"

echo "--- 返信が済んだか"
unanswered() { # unanswered <解決済みか> <書いた人:種類[:本文]...>
  local resolved="$1"; shift
  printf '%s\n' "$@" | jq -R 'split(":") | {author: {login: .[0], __typename: .[1]}, body: (.[2] // "x")}' \
    | jq -s --argjson r "$resolved" '{isResolved: $r, comments: {nodes: .}}' | run 'unanswered($owner)'
}
reviewer=kakehashi-reviewer:Bot ai=kakehashi-ai:Bot
check "指摘だけなら、済んでいない" true "$(unanswered false $reviewer)"
check "Claude が返信していれば、済んでいる" false "$(unanswered false $reviewer $ai)"
check "人間のアカウントで Claude が返信しても、済んでいる" false "$(unanswered false $reviewer "owner:User:$claude")"
check "返信の後に持ち主が書いていれば、済んでいない" true "$(unanswered false $reviewer $ai owner:User)"
check "返信の後に知らない人が書いても、済んだまま" false "$(unanswered false $reviewer $ai stranger:User)"
check "解決済みなら、済んでいる" false "$(unanswered true $reviewer)"
check "知らない人の指摘は数えない" false "$(unanswered false stranger:User)"
comments=$(jq -n --arg claude "$claude" '[
  {user: {login: "kakehashi-ai[bot]", type: "Bot"}, body: "<!-- ai-fix:review-5 --> <!-- ai-fix:comment-6 -->"},
  {user: {login: "owner", type: "User"}, body: ($claude + "<!-- ai-fix:review-7 -->")},
  {user: {login: "owner", type: "User"}, body: "<!-- ai-fix:review-8 -->"},
  {user: {login: "stranger", type: "User"}, body: "<!-- ai-fix:review-9 -->"}, {user: null, body: null}]')
check "Claude の返信にある、レビューの番号だけを取り出す" "[5,7]" "$(run 'answered($owner; "review")' <<< "$comments")"
check "会話欄のコメントの番号と、混ぜない" "[6]" "$(run 'answered($owner; "comment")' <<< "$comments")"

echo "--- 行への指摘の読み取り"
mkdir "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
[ -z "${FAIL_READ:-}" ] || exit 1
for id in A B; do echo "{\"data\":{\"repository\":{\"pullRequest\":{\"reviewThreads\":{\"nodes\":[{\"id\":\"$id\"}]}}}}}"; done
GH
chmod +x "$work/bin/gh"
list() { GH_REPO=o/r PATH="$work/bin:$PATH" bash "$scripts/list-threads.sh" 7; }
check "ページに分かれた応答を、1つの一覧にする" "A,B" "$(list | jq -r 'map(.id) | join(",")')"
FAIL_READ=1 list > /dev/null; check "読み取れなければ失敗する" 1 "$?"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
