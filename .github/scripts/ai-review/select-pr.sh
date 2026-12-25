#!/usr/bin/env bash
# CI が成功した PR を、AI がレビューするかどうか決める。
#
# 目的
#   push のたびにレビューすると、Claude の利用枠を使い続け、確認する指摘も増える。
#   同じ内容を2回見たり、古い版を見たりせず、必要な PR だけをレビューする。
#
# 全体の流れ
#
#   きっかけ: ai-review.yml の select ジョブ。CI が成功した後か、PR の番号を指定した手動の実行
#     1. 対象の PR を探す
#     2. 次のどれかに当てはまれば、レビューしない
#          - PR が閉じている、main 向けではない、fork から作られた、Dependabot が作った
#          - CI の後に新しい push があった（新しい方の CI が終わったときにレビューする）
#          - 下書きである、同じ版をレビュー済み、自動レビューの上限に達した
#          - 自動実装が作ったばかりの PR（PR を作る前に goldfish-review に確かめさせている）… check-first-version.sh。
#            ただし、人間が確かめるファイルがない PR はレビューする。「確認不要」と判定する根拠にするため … pr-impact/list-files-to-review.sh
#        手動の実行では、最後の2行は確かめない。人間が必要と判断しているため
#        自動実装が作ったばかりの PR のときだけ、PR に書く理由（notice）を出す。ほかの理由は、人間がレビューを待つ場面ではないため出さない
#        手動の実行のレビューは、自動のレビューの回数に数えない。人間が頼んだ分で、自動の分が減らないようにするため
#   結果: ステップの出力に go（true か false）、pr（番号）、sha（レビューする版）、round（自動のレビューの何回目か）、
#         total（手動の実行も含めた通しの何回目か。見出しに使う）を書く。
#         自動実装が作ったばかりの PR では、go=false と pr、notice（PR に書く理由）を書く
#
# 使い方: bash .github/scripts/ai-review/select-pr.sh
# 使う環境変数: GH_TOKEN、GH_REPO、REVIEWER（レビュー役の bot の名前）、MAX_REVIEWS（自動レビューの上限）、
#               MANUAL_MARKER（手動の実行のレビューの本文の最後にある HTML コメント）、
#               HEAD_BRANCH と HEAD_SHA（CI を動かした版。手動では空）、PR_NUMBER（手動のとき）と、GitHub Actions が用意する GITHUB_*
set -euo pipefail

skip() { # skip <理由>
  echo "::notice::レビューしません: $1"
  echo "go=false" >> "$GITHUB_OUTPUT"
  exit 0
}

# レビューしないことを、PR のコメントで人間に知らせる。何も書かないと、AI レビューを待ち続けてしまうため
skip_with_notice() { # skip_with_notice <ログに書く理由> <PR に書く理由>
  echo "::notice::レビューしません: $1"
  run_url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
  {
    echo "go=false"
    echo "pr=$number"
    echo "notice<<NOTICE_END"
    echo "$2"
    echo
    echo "確かめた版: \`$(cut -c1-7 <<< "$sha")\`（[実行ログ]($run_url)）"
    echo "NOTICE_END"
  } >> "$GITHUB_OUTPUT"
  exit 0
}

# どちらも、読み取れなければ、レビューする側に倒す
is_first_version() { [ "$(bash "$(dirname "$0")/check-first-version.sh" "$number" || true)" = true ]; }
list_files_to_review() { bash "$(dirname "$0")/../pr-impact/list-files-to-review.sh" "$number" || true; }

fields=number,state,headRefName,headRefOid,baseRefName,isCrossRepository,isDraft,author
manual=0
if [ "$GITHUB_EVENT_NAME" = workflow_dispatch ]; then
  manual=1
  pr=$(gh pr view "$PR_NUMBER" --json "$fields")
else
  # fork にも同じ名前のブランチを作れるので、このリポジトリのものだけを選ぶ
  pr=$(gh pr list --head "$HEAD_BRANCH" --state open --json "$fields" | jq 'map(select(.isCrossRepository | not))[0] // empty')
  [ -n "$pr" ] || skip "開いている PR がありません"
fi
get() { jq -r "$1" <<< "$pr"; }
number=$(get .number)
sha=$(get .headRefOid)

[ "$(get .state)" = OPEN ] || skip "PR が開いていません"
[ "$(get .baseRefName)" = main ] || skip "main 向けの PR ではありません"
[ "$(get .isCrossRepository)" = false ] || skip "fork から作られた PR です"
case "$(get .author.login)" in
  *dependabot*) skip "Dependabot の PR です" ;;
esac

history=$(gh api --paginate "repos/${GH_REPO}/pulls/${number}/reviews?per_page=100" \
  | jq -s --arg reviewer "$REVIEWER" '[add[] | select(.user.login == $reviewer)]')
# 同じ版かどうかは、手動の実行のレビューも含めて調べる。回数は、自動のレビューだけを数える
# 手動の実行かどうかは、本文の最後に MANUAL_MARKER の HTML コメントがあるかで決める。
# 本文の途中には Claude が書いた文章が入り、Claude がこの HTML コメントを書き写すこともあるため、途中にあるものは見ない
reviewed=$(jq '[.[].commit_id]' <<< "$history")
count=$(jq --arg marker "$MANUAL_MARKER" '[.[] | select(.body // "" | endswith($marker) | not)] | length' <<< "$history")

if [ "$manual" = 0 ]; then
  [ "$sha" = "$HEAD_SHA" ] || skip "CI の後に新しい push がありました"
  [ "$(get .isDraft)" = false ] || skip "下書きの PR です"
  [ "$(jq --arg sha "$sha" 'index($sha)' <<< "$reviewed")" = null ] || skip "同じ版をレビュー済みです"
  [ "$count" -lt "$MAX_REVIEWS" ] || skip "自動レビューの上限（${MAX_REVIEWS}回）に達しました"
  if is_first_version && [ -n "$(list_files_to_review)" ]; then
    skip_with_notice "自動実装が作ったばかりの PR です（作る前のレビューの結果が、PR の本文にあります）" \
      "この版には AI レビューを行いません。自動実装が作った最初の版で、PR を作る前に、別の Claude に確かめさせる手順になっているためです。結果か、確かめられなかった理由は、PR の本文の「別の Claude によるレビュー」にあります。この後に push があれば、AI レビューが動きます。"
  fi
fi

{
  echo "go=true"
  echo "pr=$number"
  echo "sha=$sha"
  echo "round=$((count + 1))"
  echo "total=$(($(jq length <<< "$history") + 1))"
} >> "$GITHUB_OUTPUT"
