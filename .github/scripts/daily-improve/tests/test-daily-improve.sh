#!/usr/bin/env bash
# 毎日の改善のスクリプト（daily-improve/）を試す。
#
# 目的
#   人間が Issue を読まずに実装が始まるので、範囲の外の改善が通ると、頼んでいない変更の PR ができる。条件ごとに、正しく止まることを確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 偽の gh を用意し、一時フォルダに小さなリポジトリの形を作る
#     2. 場面ごとにスクリプトを動かし、結果を期待と比べる
#     3. ワークフローとスクリプトで、ラベルとファイルの名前がそろっているかを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/daily-improve/tests/test-daily-improve.sh
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows="$scripts/../../workflows"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/repo/docs/notes" "$work/repo/test"
mkdir -p "$work/repo/docs/adr"
touch "$work/repo/README.md" "$work/repo/docs/adr/x.md" "$work/repo/docs/TODO.md" "$work/repo/docs/notes/a.md" "$work/repo/test/A.test.ts"
export WORK="$work" GH_REPO=o/r LABEL=Issue_毎日の改善 GITHUB_REPOSITORY_OWNER=o GITHUB_OUTPUT="$work/output"
# 検査で見つかるべき文字列。このファイル自体が検査に掛からないように、分けて書く
fake_token="ghp""_aaaaaaaaaaaaaaaaaaaaaaaa"
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
  "issue list") cat "$WORK/issues.json" ;;
  "issue create") echo "$*" >> "$WORK/log"; echo "https://github.com/o/r/issues/12" ;;
  "workflow run") [ -n "${FAIL_RUN:-}" ] && exit 1; echo "$*" >> "$WORK/log" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

echo "--- 始めてよいか"
issue() { # issue <状態> <閉じた理由> <作った人> <題名>
  jq -n --arg s "$1" --arg r "$2" --arg a "$3" --arg t "$4" '{number: 5, title: $t, state: $s, stateReason: $r, author: {login: $a}}'
}
day() { jq -s . > "$work/issues.json"; : > "$GITHUB_OUTPUT"; bash "$scripts/select-day.sh" > "$work/out" 2>&1; echo "$? $(grep -v EOF_ "$GITHUB_OUTPUT" | paste -sd'|')"; }
check "前の改善がなければ始める" "0 go=true|なし" "$(: | day)"
check "開いている改善があれば始めない" "0 go=false" "$(issue OPEN "" app/github-actions A | day)"
check "人間が作った Issue は数えない" "0 go=true|なし" "$(issue OPEN "" o A | day)"
check "閉じた改善を、対応済みと見送りに分けて渡す" "0 go=true|- 対応済み: A|- 見送り: B" \
  "$({ issue CLOSED COMPLETED app/github-actions A; issue CLOSED NOT_PLANNED app/github-actions B; } | day)"

echo "--- Issue を作る"
echo "[]" > "$work/issues.json"
proposal() { # proposal [変える項目（jq の式）]
  jq -n '{found: true, reason: "r", title: "手順を直す", goal: "困る", changes: [{path: "README.md", status: "modified", what: "直す"}], acceptance: ["直っている"]}' | jq "${1:-.}"
}
create() { : > "$work/log"; (cd "$work/repo" && PROPOSAL=$(proposal "${1:-.}") bash "$scripts/create-issue.sh" > "$work/out" 2>&1); echo "$? $(grep -c '^issue create' "$work/log") $(grep -c '^workflow run' "$work/log")"; }
check "範囲の中なら、Issue を作って自動実装を始める" "0 1 1" "$(create)"
check "題名、2つのラベル、担当を付ける" 1 "$(grep -c -- '--title \[AI\] 手順を直す --body' "$work/log")"
check "ラベルと担当" 1 "$(grep -c -- '--label Issue_毎日の改善 --label Issue_確認待ち --assignee o$' "$work/log")"
check "作った Issue の番号で始める" 1 "$(grep -cF 'workflow run ai-implement.yml --ref main -f issue_number=12' "$work/log")"
check "依頼のフォームと同じ見出しにする" 4 "$(grep -cE '(^|--body )### (目的|作るもの・変更するもの|完了の条件|やらないこと)$' "$work/log")"
check "直すところがなければ、何もせずに成功する" "0 0 0" "$(create '.found = false | .title = "" | .changes = []')"
change() { create ".changes = [{path: \"$1\", status: \"$2\", what: \"w\"}]"; }
check "新しい文書は頼める" "0 1 1" "$(change docs/notes/b.md added)"
check ".github/ の文書も頼める" "0 1 1" "$(change .github/docs/b.md added)"
check "新しいテストは頼める" "0 1 1" "$(change test/B.test.ts added)"
check "今あるテストの変更は頼めない" "1 0 0" "$(change test/A.test.ts modified)"
check "今あるテストを「追加」と書いても頼めない" "1 0 0" "$(change test/A.test.ts added)"
check "ない文書の「変更」は頼めない" "1 0 0" "$(change docs/notes/c.md modified)"
for path in docs/.claude/rules/x.md docs/rules/x.md docs/adr/x.md docs/TODO.md .github/x.md .github/docs/CLAUDE.md .github/docs/../x.md .github/workflows/README.md app/A.vue CLAUDE.md docs/../CLAUDE.md docs/../.github/x.md docs//rules/x.md docs//adr/y.md; do
  check "範囲の外は頼めない: $path" "1 0 0" "$(change "$path" added)"
done
check "/ を重ねても、今ある設計判断の変更は頼めない" "1 0 0" "$(change docs//adr/x.md modified)"
check "/ を重ねても、TODO の変更は頼めない" "1 0 0" "$(change docs//TODO.md modified)"
mkdir -p "$work/repo/.github"; touch "$work/repo/.github/labels.yml"
check "任せてよいファイルでも、文書とテスト以外は頼めない" "1 0 0" "$(change .github/labels.yml modified)"
check "範囲の中と外が混ざれば頼めない" "1 0 0" "$(create '.changes += [{path: "mise.toml", status: "modified", what: "w"}]')"
check "変えるファイルがなければ頼めない" "1 0 0" "$(create '.changes = []')"
check "題名が空なら頼めない" "1 0 0" "$(create '.title = " "')"
check "トークンの形があれば、公開しない" "1 0 0" "$(create ".goal = \"$fake_token\"")"
check "自動実装を始められなければ、Issue を残して失敗する" "1 1 0" "$(FAIL_RUN=1 create)"
issue OPEN "" app/github-actions A | jq -s 'map(.url = "https://example.com/5")' > "$work/issues.json"
check "前の改善の Issue が開いていれば、ジョブを再実行しても2件目を作らない" "1 0 0" "$(create)"
check "開いている Issue と、始め方を知らせる" 1 "$(grep -c 'https://example.com/5。.*Issue_Workflows実行依頼' "$work/out")"

echo "--- ワークフローとの食い違い"
check "ラベルの名前がそろっている" "1/1" "$(grep -cE "^  LABEL: $LABEL\$" "$workflows/daily-improve.yml")/$(grep -cE "^ +DAILY_LABEL: $LABEL\$" "$workflows/ai-implement.yml")"
check "Claude には、ファイルを読む道具だけを渡す" 1 "$(grep -cE '^ +--tools "Read,Grep,Glob"$' "$workflows/daily-improve.yml")"
check "Claude のジョブに、書き込みの権限がない" 0 "$(awk '/^  propose:/ { p=1; next } /^  create:/ { p=0 } p' "$workflows/daily-improve.yml" | grep -cE '^ +[a-z-]+: write')"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
