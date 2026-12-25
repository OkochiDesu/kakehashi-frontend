#!/usr/bin/env bash
# 開いている PR に、影響レベル（小、中、大）のラベルを付ける。
#
# 目的
#   人間が、よく確かめる PR を見分けられるようにする。マージした後も残し、任せる範囲を広げてよいかを決めるときに使う。
#
# 全体の流れ
#
#   きっかけ: pr-ready.yml
#     1. 開いている、main 向けの、このリポジトリのブランチの PR を集める
#     2. 変えたファイルから影響レベルを決め、ラベルを付ける。push で変わったら付け替える … read-impact-level.sh
#   結果: GitHub からの読み取りか書き込みに失敗したら、終了コード 1。読み取れなかった PR のラベルは変えない
#
# 使い方: bash .github/scripts/pr-impact/update-impact-label.sh
# 使う環境変数: GH_TOKEN、GH_REPO、IMPACT_LABELS（影響レベルのラベル。コンマ区切りで、最後の文字がレベル）
#
# 前提
#   - このラベルは、マージしてよいかの判定には使わない。判定は check-review-needed.sh が、変えたファイルを読み直して行う
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
failed=0

prs=$(gh pr list --state open --base main --limit 100 --json number,isCrossRepository,labels \
  | jq -r '.[] | select(.isCrossRepository | not) | "\(.number) \([.labels[].name] | join(","))"')
while read -r number labels; do
  [ -n "$number" ] || continue
  if ! level=$(bash "$here/read-impact-level.sh" "$number"); then
    echo "::error::#${number}: 影響レベルを読み取れなかったので、ラベルを変えません"
    failed=1
    continue
  fi
  add="" remove=""
  for label in ${IMPACT_LABELS//,/ }; do
    has=false
    if [[ ",$labels," == *",$label,"* ]]; then has=true; fi
    if [[ "$label" == *"$level" ]]; then
      [ "$has" = true ] || add="$label"
    elif [ "$has" = true ]; then
      remove="${remove:+$remove,}$label"
    fi
  done
  options=()
  [ -z "$remove" ] || options+=(--remove-label "$remove")
  [ -z "$add" ] || options+=(--add-label "$add")
  echo "#${number}: 影響レベル${level}"
  [ "${#options[@]}" = 0 ] || gh pr edit "$number" "${options[@]}" || failed=1
done <<< "$prs"
exit "$failed"
