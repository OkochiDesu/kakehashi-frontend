#!/usr/bin/env bash
# .github/labels.yml のラベルの一覧と、コードの中のラベルの名前が食い違わないことを試す。
#
# 目的
#   GitHub のラベルは sync-labels.yml が一覧のとおりに作り、一覧にないものは消す。
#   コードで使う名前が一覧になければ、その名前のラベルは GitHub になく、ラベルの付け替えや自動実装が失敗する。
#   書き間違いや一覧への足し忘れを、マージの前に CI で見つける。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 一覧の書き方（名前の重なり、色の形）を調べる
#     2. ワークフロー、スクリプト、hook、文書の中のラベルの名前を集め、すべて一覧にあるか調べる
#     3. set-status.sh の Issue の状態の並びが、一覧の「Issue_」のラベルの並びと同じか調べる
#     4. 2の集め方が、一覧にない名前を見つけられることを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/sync-labels/tests/test-sync-labels.sh
#
# 前提
#   - ラベルの名前は、「Issue_」か「PR_」で始まり、日本語を含むものとして集める。
#     PR_NUMBER のような環境変数の名前と見分けるため（日本語を含めることは .github/labels.yml の決まり）
#   - docs/adr/ と、このファイルは集めない。ADR には前の名前や選ばなかった名前を、このファイルには一覧にない名前を、わざと書くため
set -u

root=$(cd "$(dirname "$0")/../../../.." && pwd)
labels="$root/.github/labels.yml"
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 一覧の名前を、書いた順に1行ずつ出す
names=$(sed -n 's/^- name: "\(.*\)"$/\1/p' "$labels")
# 文章から、ラベルの名前に見えるものを1行ずつ出す
collect() { # collect <ファイル...>
  perl -CSDA -ne 'while (/(?<![\p{L}\p{N}_])((?:Issue|PR)_[\p{L}\p{N}]+)/g) { my $n = $1; print "$n\n" if $n =~ /[^\x00-\x7f]/ }' "$@"
}

echo "--- 一覧の書き方"
check "名前が1つ以上ある" true "$([ -n "$names" ] && echo true || echo false)"
check "名前が重ならない" "" "$(sort <<< "$names" | uniq -d)"
check "どのラベルにも、名前、色、説明がある" "$(grep -c '^- name: ' "$labels")/$(grep -c '^- name: ' "$labels")" \
  "$(grep -cE '^  color: "#[0-9a-f]{6}"$' "$labels")/$(grep -c '^  description: ' "$labels")"

echo "--- コードの中の名前が、一覧にある"
files=$(cd "$root" && git ls-files -co --exclude-standard -- .github .claude CLAUDE.md README.md docs ':!docs/adr' ':!.github/labels.yml' ':!.github/scripts/sync-labels/tests/test-sync-labels.sh' | sed "s|^|$root/|")
used=$(collect $files | sort -u)
check "コードの中から、ラベルの名前を集められる" true "$(grep -qx "Issue_Workflows実行依頼" <<< "$used" && echo true || echo false)"
check "一覧にない名前がない" "" "$(comm -23 <(echo "$used") <(sort -u <<< "$names") | tr '\n' ' ')"

echo "--- Issue の状態の並び"
statuses=$(sed -n "s/^statuses='\(.*\)'$/\1/p" "$root/.github/scripts/ai-implement/set-status.sh" | jq -r '.[]')
# Issue_毎日の改善 は、状態ではなく種類を表す
check "set-status.sh の並びが、一覧の Issue の状態のラベルの並びと同じ" "$(grep '^Issue_' <<< "$names" | grep -vx 'Issue_毎日の改善' | tr '\n' ' ')" "$(tr '\n' ' ' <<< "$statuses")"

echo "--- 集め方の確かめ"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf '%s\n' '「PR_存在しない」を付ける' 'PR_NUMBER と Issue_ と label%3APR_%E7 は名前ではない' > "$work/sample.md"
check "一覧にない名前を見つける" "PR_存在しない" "$(collect "$work/sample.md" | tr '\n' ' ' | sed 's/ $//')"

if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
