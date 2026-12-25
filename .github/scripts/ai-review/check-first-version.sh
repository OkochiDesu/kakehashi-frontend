#!/usr/bin/env bash
# 自動実装が作った最初の版のままで、PR を作る前のレビューの結果が残っている PR かどうかを調べる。
#
# 目的
#   自動実装は PR を作る前に別の Claude に確かめさせるので、最初の版には AI レビューを省く。
#   コミットの数だけで見分けると、途中で終わって確かめていない PR や、コミットを作り直した PR まで「確かめた」とみなしてしまう。
#
# 全体の流れ
#
#   きっかけ: AI レビューを動かすか決めるとき（select-pr.sh）と、ラベル「PR_確認待ち」を付けるか決めるとき（pr-ready/update-pr-ready.sh）
#     1. 次をすべて満たすか、順に調べる
#          - ブランチが自動実装のもの（ai/issue-*）で、コミットが1つ
#          - PR の本文に、見出し「別の Claude によるレビュー」がある（途中で終わった PR にはない）
#          - ブランチを force push で書き換えていない（コミットを作り直すと、数は1のまま中身が変わる）
#   結果: 満たせば true、満たさなければ false を表示する。GitHub から読み取れなければ、終了コード 1
#
# 使い方: bash .github/scripts/ai-review/check-first-version.sh <PR の番号>
# 使う環境変数: GH_TOKEN、GH_REPO
#
# 前提
#   - 見出しは、ai-implement.yml の指示で Claude に書かせている。変えるときは両方を直す（食い違いは test-ai-review.sh が見つける）
#   - 分かるのは結果が書かれていることまで。レビューを行えなかったときも、その理由が同じ見出しに書かれる
set -euo pipefail

pr=$(gh api "repos/${GH_REPO}/pulls/$1")
if ! jq -e '(.head.ref | startswith("ai/issue-")) and .commits == 1
    and (.body // "" | test("(^|\n)## 別の Claude によるレビュー[ \r]*(\n|$)"))' <<< "$pr" > /dev/null; then
  echo false
  exit 0
fi
pushed=$(gh api --paginate "repos/${GH_REPO}/issues/$1/timeline?per_page=100" \
  | jq -s '[add[] | select(.event == "head_ref_force_pushed")] | length')
[ "$pushed" = 0 ] && echo true || echo false
