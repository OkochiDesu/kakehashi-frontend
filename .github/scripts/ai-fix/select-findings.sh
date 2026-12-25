#!/usr/bin/env bash
# PR に付いた、まだ返信していない指摘か、PR の CI の失敗を集め、Claude に直させるかどうか決める。
#
# 目的
#   公開のリポジトリでは、知らない人も PR にコメントできる。すべてを Claude に渡すと、悪意のある指示で動くおそれがある。
#   リポジトリの持ち主とレビュー役の bot の指摘だけを、GitHub から読み直して選ぶ。
#
# 全体の流れ
#
#   きっかけ: ai-fix.yml の select ジョブ。レビューが送信された後、PR にコメントが書かれた後、PR の CI が失敗した後、PR の番号を指定した手動の実行
#     1. 対象の PR を探す。開いていない、main 向けではない、fork から作られた PR なら、直さない
#     2. 次のどちらかに当てはまれば、直さないが、人間に理由を知らせる
#          - kakehashi-ai が作った PR ではない
#          - Claude に変えさせないファイル（.github/workflows/ など）を変える PR … scripts/config-files/filter-config-files.sh
#     3. 返信していない指摘を集める。誰が書いたかと、返信が済んだかは scripts/pr-comments/pr-comments.jq で見分ける
#          - 行へのコメント: 解決しておらず、持ち主かレビュー役が始めて、最後が Claude の返信ではないもの。知らない人が書いたものは数えない。Claude の返信には、持ち主のアカウントで投稿したものも含む
#          - レビューの本文: 持ち主が書いたものと、レビュー役の「差分にない行への指摘」
#          - PR の会話欄のコメント: 持ち主が書いたもの
#     4. 1件もなければ、直さない。2に当てはまり、1件以上あれば、PR に書く理由（notice）を出す
#   CI の失敗のとき（CI_RUN_ID があるとき）は、3と4の代わりに次を行う
#     a. kakehashi-ai が作った PR ではないか、CI の後に新しい push があれば、何も書かずに終わる
#     b. 直してよい失敗なら、1件の指摘にする。直さないなら、理由（ci_notice）を出す … collect-ci-failure.sh
#   結果: ステップの出力に go（true か false）、pr、sha、branch と、2のときは notice と ai_findings（AI レビューの指摘が残っていれば true）、b で直さないときは ci_notice を書く。
#         指摘は $RUNNER_TEMP/findings/ の findings.json（返信に使う）と issue.md（Claude が読む）に書く。
#         issue.md には、持ち主がこの PR で頼んだこと（対応済みのものも含む）も書く
#
# 使い方: bash .github/scripts/ai-fix/select-findings.sh
# 使う環境変数: GH_TOKEN、GH_REPO、HEAD_BRANCH（レビューか CI のブランチ。手動では空）、PR_NUMBER（手動とコメントのとき）、
#               CI の失敗のときだけ CI_RUN_ID と、collect-ci-failure.sh が使うもの、GitHub Actions が用意する GITHUB_* と RUNNER_TEMP
set -euo pipefail

skip() { # skip <理由>
  echo "::notice::自動では直しません: $1"
  echo "go=false" >> "$GITHUB_OUTPUT"
  exit 0
}

comments_dir="$(dirname "$0")/../pr-comments"
out="$RUNNER_TEMP/findings"
mkdir -p "$out"

fields=number,state,title,body,headRefName,headRefOid,baseRefName,isCrossRepository,author
if [ "$GITHUB_EVENT_NAME" = workflow_dispatch ] || [ "$GITHUB_EVENT_NAME" = issue_comment ]; then
  pr=$(gh pr view "$PR_NUMBER" --json "$fields")
else
  # fork にも同じ名前のブランチを作れるので、このリポジトリのものだけを選ぶ
  pr=$(gh pr list --head "$HEAD_BRANCH" --state open --json "$fields" | jq 'map(select(.isCrossRepository | not))[0] // empty')
  [ -n "$pr" ] || skip "開いている PR がありません"
fi
get() { jq -r "$1" <<< "$pr"; }
number=$(get .number)

[ "$(get .state)" = OPEN ] || skip "PR が開いていません"
[ "$(get .baseRefName)" = main ] || skip "main 向けの PR ではありません"
[ "$(get .isCrossRepository)" = false ] || skip "fork から作られた PR です"
# 次の2つは直さないが、指摘があれば人間に理由を知らせる。人間には、自動修正が動かなかったことが見えないため
unsupported=""
by_ai=true
config=""
if [ "$(get .author.login)" != app/kakehashi-ai ]; then
  by_ai=false
  unsupported="このPRは kakehashi-ai[bot] が作ったものではないため、指摘への自動の対応（PR - AI fix）は行いません。自動で直すのは、AI が作った PR だけです。指摘への対応は、PR を作った人が行ってください。"
else
  files=$(gh api --paginate "repos/${GH_REPO}/pulls/${number}/files?per_page=100" | jq -r '.[] | .filename, .previous_filename // empty')
  filter="$(dirname "$0")/../config-files/filter-config-files.sh"
  config=$(bash "$filter" config <<< "$files")
  human_only=$(bash "$filter" human-only <<< "$files" | sort -u | sed 's/.*/`&`/' | paste -sd, | sed 's/,/、/g')
  if [ -n "$human_only" ]; then
    unsupported="このPRは、AI に変更させないファイル（${human_only}）を変えるため、指摘への自動の対応（PR - AI fix）は行いません。AI への制限を決めるファイルを、GitHub 上の AI に書き換えさせないためです。指摘への対応は、手元の Claude Code に頼んでください。"
  fi
fi

if [ -n "${CI_RUN_ID:-}" ]; then
  # 人間が作った PR は、作った人が直す。CI の結果は PR の画面に出るので、ここでは何も書かない
  [ "$by_ai" = true ] || skip "CI の失敗を自動で直す PR ではありません"
  [ "$(get .headRefOid)" = "$CI_HEAD_SHA" ] || skip "CI の後に新しい push がありました"
  notice=$(CONFIG_CHANGED="${config:+true}" bash "$(dirname "$0")/collect-ci-failure.sh" "$number" "$out/findings.json")
  if [ -n "$notice" ]; then
    echo "::notice::CI の失敗を自動では直しません: $(head -1 <<< "$notice")"
    {
      echo "go=false"
      echo "pr=$number"
      echo "ci_notice<<NOTICE_END"
      echo "$notice"
      echo "NOTICE_END"
    } >> "$GITHUB_OUTPUT"
    exit 0
  fi
else
  # PR の行、レビューの本文、会話欄から、返信していない指摘を集める
  bash "$comments_dir/list-threads.sh" "$number" > "$RUNNER_TEMP/threads.json"
  gh api --paginate "repos/${GH_REPO}/pulls/${number}/reviews?per_page=100" | jq -s add > "$RUNNER_TEMP/reviews.json"
  gh api --paginate "repos/${GH_REPO}/issues/${number}/comments?per_page=100" | jq -s add > "$RUNNER_TEMP/comments.json"

  jq -n -L "$comments_dir" --arg owner "$GITHUB_REPOSITORY_OWNER" \
    --slurpfile threads "$RUNNER_TEMP/threads.json" --slurpfile reviews "$RUNNER_TEMP/reviews.json" --slurpfile comments "$RUNNER_TEMP/comments.json" '
    include "pr-comments";
    # role が null の、信用しない相手のコメントは、Claude に渡さない
    ($comments[0] | answered($owner; "review")) as $answered
    | ($comments[0] | answered($owner; "comment")) as $answered_comments
    | [
        ($threads[0][] | select(unanswered($owner)) | . as $thread | talk($owner) as $talk
          | {kind: "thread", node: $thread.id, comment: $thread.comments.nodes[0].databaseId, seen: ($thread.comments.nodes | length),
             human: any($talk[]; .role == "人間"),
             place: "\($thread.path):\($thread.line // $thread.originalLine // "行は不明")", $talk}),
        ($reviews[0][] | role($owner) as $role
          | select(($role == "人間" and (.state == "COMMENTED" or .state == "CHANGES_REQUESTED") and (.body | test("\\S")))
              or ($role == "AI レビュー" and has_findings_in_body))
          | select(.id | IN($answered[]) | not)
          | {kind: "review", review: .id, place: "レビューの本文", talk: [{role: $role, body}]}),
        ($comments[0][] | select(role($owner) == "人間" and (.body | test("\\S")))
          | select(.id | IN($answered_comments[]) | not)
          | {kind: "comment", comment: .id, place: "PR のコメント", talk: [{role: "人間", body}]})
      ]
    | to_entries | map({id: (.key + 1)} + .value)
  ' > "$out/findings.json"
fi

count=$(jq length "$out/findings.json")
[ "$count" -gt 0 ] || skip "返信していない指摘がありません"

if [ -n "$unsupported" ]; then
  echo "::notice::自動では直しません: $unsupported"
  run_url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
  {
    echo "go=false"
    echo "pr=$number"
    echo "ai_findings=$(jq 'any(.[]; .talk[0].role == "AI レビュー")' "$out/findings.json")"
    echo "notice<<NOTICE_END"
    echo "$unsupported"
    echo
    # 件数は書かない。人間の返信は返信として数えないので、人間が作った PR では実際と合わないため
    echo "最後に確かめた版: \`$(get .headRefOid | cut -c1-7)\`（[実行ログ]($run_url)）。このコメントは、指摘が付くたびに書き直します。"
    echo "NOTICE_END"
  } >> "$GITHUB_OUTPUT"
  exit 0
fi

{
  echo "# 依頼: PR の指摘に対応する"
  echo
  jq -r '.[] | "## 指摘 \(.id)（\(.place)）\n\n" + ([.talk[] | "**\(.role)**: \(.body)\n"] | join("\n"))' "$out/findings.json"
  echo "---"
  echo
  echo "# 参考: 指摘された PR の説明"
  echo
  get '"タイトル: " + .title + "\n\n" + .body'
  # 前に対応した持ち主の頼みも渡す。渡さないと、その頼みで入れた変更を取り消す AI レビューの指摘に、そのまま従ってしまう（kakehashi-backend#71）
  if [ -f "$RUNNER_TEMP/comments.json" ]; then
    jq -nr -L "$comments_dir" --arg owner "$GITHUB_REPOSITORY_OWNER" \
      --slurpfile threads "$RUNNER_TEMP/threads.json" --slurpfile reviews "$RUNNER_TEMP/reviews.json" --slurpfile comments "$RUNNER_TEMP/comments.json" '
      include "pr-comments";
      [
        ($comments[0][] | select(role($owner) == "人間") | {place: "会話欄", body}),
        ($reviews[0][] | select(role($owner) == "人間") | {place: "レビューの本文", body}),
        ($threads[0][] | . as $thread | .comments.nodes[]
          | select(role($owner) == "人間")
          | {place: "\($thread.path):\($thread.line // $thread.originalLine // "行は不明")", body})
      ]
      | map(select(.body // "" | test("\\S")))
      | if length == 0 then empty else
          "\n---\n\n# 参考: 持ち主がこの PR で頼んだこと（対応済みのものも含む）\n\n"
          + (map("## \(.place)\n\n\(.body)\n") | join("\n"))
        end'
  fi
} > "$out/issue.md"

echo "指摘 ${count}件に対応します: #${number}"
{
  echo "go=true"
  echo "pr=$number"
  echo "sha=$(get .headRefOid)"
  echo "branch=$(get .headRefName)"
} >> "$GITHUB_OUTPUT"
