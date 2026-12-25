#!/usr/bin/env bash
# 数えた数字を、metrics ブランチの prs/<PR の番号>.json に残す。
#
# 目的
#   Langfuse の無料の範囲では、30日より前の記録を見られない。使用量の成果物も30日で消える。
#   長く比べられるように、同じ数字を GitHub にも残す。
#
# 全体の流れ
#
#   きっかけ: record-metrics.yml の save ジョブ。send ジョブが Langfuse に送り終え、collect ジョブの成果物を受け取った後
#     1. metrics ブランチの中身を読む。ブランチがまだなければ、履歴のない新しいブランチとして始める
#     2. 数えたファイルを足し、変わっていれば commit して push する
#
# 使い方: bash .github/scripts/record-metrics/save-metrics.sh <数えたファイルのフォルダ>
#
# 前提
#   - metrics ブランチはデータだけを置く場所で、main にはマージしない
#   - origin に push できる認証が要る
set -euo pipefail

source=$(cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 作業フォルダ（main）には触らず、専用のインデックスで組み立てる
export GIT_INDEX_FILE="$work/index"
parent=()
status=0
git ls-remote --exit-code --heads origin metrics > /dev/null || status=$?
if [ "$status" = 0 ]; then
  git fetch -q --depth=1 origin metrics
  before=$(git rev-parse FETCH_HEAD)
  git read-tree "$before"
  parent=(-p "$before")
elif [ "$status" != 2 ]; then
  echo "::error::metrics ブランチを調べられなかったため、中止しました"
  exit 1
fi

for file in "$source"/*.json; do
  name=$(basename "$file")
  [[ "$name" =~ ^[0-9]+\.json$ ]] || { echo "::error::PR の番号ではないファイルがあります: $name"; exit 1; }
  # 文章は、暗号化してあっても残さない。このブランチは公開され、消えないため
  jq 'del(.usage[].transcript)' "$file" > "$work/file"
  git update-index --add --cacheinfo "100644,$(git hash-object -w "$work/file"),prs/$name"
done

tree=$(git write-tree)
if [ "$status" = 0 ] && [ "$tree" = "$(git rev-parse "$before^{tree}")" ]; then
  echo "変わった数字はありません"
  exit 0
fi
export GIT_AUTHOR_NAME="github-actions[bot]" GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
commit=$(git commit-tree "$tree" "${parent[@]}" -m "chore: 評価の数字を記録する")
git push -q origin "$commit:refs/heads/metrics"
echo "metrics ブランチに記録しました: $commit"
