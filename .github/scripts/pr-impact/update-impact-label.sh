#!/usr/bin/env bash
# 人間がレビューしてよい PR に、確認が要るかどうかの判定をラベルで付ける。
#
# 目的
#   影響の小さい PR だけを、人間が見ずにマージする（merge-small-prs.sh）。どちらの PR かを一覧で見分けられるようにし、
#   判定が当たっていたかを、人間の指摘や取り消しの記録と比べられるようにする。
#
# 全体の流れ
#
#   きっかけ: pr-ready.yml。ラベル「PR_確認待ち」を付け外しした後
#     1. 開いている、main 向けの、このリポジトリのブランチの PR を集める
#     2. 「PR_確認待ち」（READY_LABEL）がなければ、判定のラベルを外す。CI や AI レビューの途中で、判定できないため
#     3. あれば判定し、「確認不要」か「要確認」のラベルを付ける … check-review-needed.sh
#     4. 「確認不要」の PR が1つでもあれば、ステップの出力 found を true にする。マージするジョブを動かすかを決めるため
#   結果: PR ごとに、判定と理由を表示する。GitHub からの読み取りか書き込みに失敗したら、終了コード 1。そのときは「確認不要」を付けない
#
# 使い方: bash .github/scripts/pr-impact/update-impact-label.sh
# 使う環境変数: GH_TOKEN、GH_REPO、READY_LABEL、SKIP_LABEL（確認不要）、NEEDED_LABEL（要確認）、REVIEWER（レビュー役の bot の名前）、MAX_REVIEWS、GITHUB_OUTPUT
#
# 前提
#   - 判定の理由は docs/adr/infra-0023-pr-impact.md
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
found=false
failed=0

set_label() { # set_label <PR の JSON> <ラベル> <付けるなら true>
  local number has
  number=$(jq -r .number <<< "$1")
  has=$(jq --arg label "$2" 'any(.labels[]; .name == $label)' <<< "$1")
  [ "$has" != "$3" ] || return 0
  if [ "$3" = true ]; then gh pr edit "$number" --add-label "$2"; else gh pr edit "$number" --remove-label "$2"; fi
}

prs=$(gh pr list --state open --base main --limit 100 --json number,headRefOid,isCrossRepository,labels \
  | jq -c '.[] | select(.isCrossRepository | not)')
while IFS= read -r pr; do
  [ -n "$pr" ] || continue
  number=$(jq -r .number <<< "$pr")
  skip=false needed=false
  if [ "$(jq --arg label "$READY_LABEL" 'any(.labels[]; .name == $label)' <<< "$pr")" = false ]; then
    echo "#${number}: まだ判定しません（${READY_LABEL} がない）"
  elif ! reason=$(bash "$here/check-review-needed.sh" "$number" "$(jq -r .headRefOid <<< "$pr")"); then
    echo "::error::#${number}: GitHub から読み取れなかったので、要確認にします"
    needed=true
    failed=1
  elif [ -n "$reason" ]; then
    echo "#${number}: 要確認（${reason}）"
    needed=true
  else
    echo "#${number}: 確認不要"
    skip=true
  fi
  # 外す方を先にして、2つが同時に付いている時間を作らない
  if [ "$skip" = true ]; then
    { set_label "$pr" "$NEEDED_LABEL" false && set_label "$pr" "$SKIP_LABEL" true && found=true; } || failed=1
  else
    { set_label "$pr" "$SKIP_LABEL" false && set_label "$pr" "$NEEDED_LABEL" "$needed"; } || failed=1
  fi
done <<< "$prs"
echo "found=${found}" >> "$GITHUB_OUTPUT"

if [ "$failed" = 1 ]; then echo "::error::判定できなかった PR か、ラベルを付け外しできなかった PR があります。実行ログの「Re-run jobs」でやり直してください"; fi
exit "$failed"
