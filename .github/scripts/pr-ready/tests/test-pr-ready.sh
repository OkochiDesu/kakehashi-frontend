#!/usr/bin/env bash
# 開いている PR の状態を表すラベルを、update-pr-ready.sh と clear-working-labels.sh が正しく付け外しすることを試す。
#
# 目的
#   判定に誤りがあると、壊れた版や AI が直している途中の版を、人間がレビューしてよいと思ってしまう。
#   逆に、レビューしてよい版にラベルが付かないと、人間が待ち続ける。条件ごとに、正しく判定することを確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 偽の gh を用意し、PR、CI の結果、レビュー、行への指摘、コメントを、一時フォルダのファイルで返す
#     2. 場面ごとにファイルを変えて update-pr-ready.sh を動かし、ラベルの付け外しを期待と比べる
#     3. 同じように clear-working-labels.sh を動かし、作業が終わった PR からだけ「PR_AIレビュー中」と「PR_AI修正中」を外すことを確かめる
#     4. AI を動かす3つのワークフローが、作業中のラベルを始めに付け、失敗しても外すことと、実行の名前の形を確かめる
#     5. pr-ready.yml と ai-review.yml の設定が同じかを比べ、push の後に古いラベルを外すきっかけがつながっているかを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/pr-ready/tests/test-pr-ready.sh
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows="$scripts/../../workflows"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
export WORK="$work" GITHUB_RUN_ID=1
export GH_REPO=o/r READY_LABEL=PR_確認待ち SKIP_LABEL=PR_確認不要 STUCK_LABEL=PR_AI対応不可 REVIEWING_LABEL=PR_AIレビュー中 FIXING_LABEL=PR_AI修正中 GITHUB_OUTPUT="$work/output" REVIEWER="kakehashi-reviewer[bot]" MAX_REVIEWS=2 MANUAL_MARKER="<!-- ai-review: manual -->" WORK="$work"
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。$WORK のファイルを応答として返し、ラベルの付け外しは $WORK/log に残す
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
RUNNING="${RUNNING:-}"
case "$*" in
  "pr list"*"--label "*) jq --arg label "$6" 'map(select(any(.labels[]; .name == $label)))' "$WORK/prs.json" | jq -r "${@: -1}" ;;
  "run list"*) # 実行 1 は、この処理を動かしている実行。実行 2 は、もう終わったもの。RUNNING は「ワークフローのファイル:実行の名前の最後」
    [ -n "${FAIL_READ:-}" ] && exit 1
    jq -n --arg other "$([ "$4" = "${RUNNING%%:*}" ] && echo "${RUNNING#*:}")" '[{databaseId: 1, status: "in_progress", displayTitle: "x（feat/a）"},
      {databaseId: 2, status: "completed", displayTitle: "x（feat/a）"}, ({databaseId: 3, status: "queued", displayTitle: "x\($other)"} | select($other != ""))]' | jq -r "${@: -1}" ;;
  "pr list"*) cat "$WORK/prs.json" ;;
  *"check_name=human-tasks"*) echo "${HUMAN_TASKS:-success}" ;;
  *"/check-runs"*) [ -n "${FAIL_READ:-}" ] && exit 1; jq -r "${@: -1}" "$WORK/checks.json" ;;
  "api --paginate repos/o/r/pulls/7/reviews"*) cat "$WORK/reviews.json" ;;
  "api repos/o/r/pulls/7") jq '.[0] | {user: {login: (.author.login | sub("^app/(?<n>.*)$"; "\(.n)[bot]"))}, head: {sha: .headRefOid}}' "$WORK/prs.json" ;;
  *"/pulls/7/files?"*) echo "[{\"filename\": \"${CHANGED:-src/main/A.kt}\", \"status\": \"modified\"}]" ;;
  "api repos/o/r/pulls/7 --jq .changed_files") echo 1 ;;
  "api graphql"*) jq '{data: {repository: {pullRequest: {reviewThreads: {nodes: .}}}}}' "$WORK/threads.json" ;;
  "api --paginate repos/o/r/pulls/7/comments"*) [ -n "${FAIL_JUDGE:-}" ] && exit 1; echo '[]' ;;
  "api --paginate repos/o/r/issues/7/comments"*) cat "$WORK/comments.json" ;;
  "pr edit"*)
    [ -n "${FAIL_EDIT:-}" ] && exit 1
    echo "$*" >> "$WORK/log" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

pr() { # pr [変える項目（jq の式）]
  jq -n '[{number: 7, author: {login: "o"}, headRefName: "feat/a", headRefOid: "new", isDraft: false, isCrossRepository: false, labels: []}]' | jq "${1:-.}" > "$work/prs.json"
}
checks() { # checks <結果...> : 後ろほど新しい実行
  printf '%s\n' "$@" | jq -R '{conclusion: .}' | jq -s '{check_runs: (to_entries | map(.value + {started_at: "2026-12-21T00:0\(.key):00Z"}) | reverse)}' > "$work/checks.json"
}
reviews() { # reviews <レビュー役が見た版...>。「版:manual」は手動の実行、「版:body」は差分にない行への指摘があるレビュー（番号 55）
  printf '%s\n' "$@" | jq -R 'select(. != "") | split(":") | {id: (if .[1] == "body" then 55 else 1 end), user: {login: "kakehashi-reviewer[bot]"}, commit_id: .[0],
    body: (if .[1] == "manual" then "本文\n" + env.MANUAL_MARKER elif .[1] == "body" then "### 差分にない行への指摘" else "本文" end)}' \
    | jq -s '. + [{id: 2, user: {login: "o"}, commit_id: "new", body: "### 差分にない行への指摘"}]' > "$work/reviews.json"
}
thread() { # thread <解決済みか> <書いた人:種類[:本文]...> : 行への指摘を1つ足す
  local resolved="$1"; shift
  printf '%s\n' "$@" | jq -R 'split(":") | {author: {login: .[0], __typename: .[1]}, body: (.[2] // "")}' \
    | jq -s --argjson resolved "$resolved" '{isResolved: $resolved, comments: {nodes: .}}' > "$work/thread.json"
  jq --slurpfile t "$work/thread.json" '. + $t' "$work/threads.json" > "$work/t.json" && mv "$work/t.json" "$work/threads.json"
}
comment() { # comment <書いた人> <種類> <本文> : 会話欄のコメントを足す
  jq --arg login "$1" --arg type "$2" --arg body "$3" '. + [{user: {login: $login, type: $type}, body: $body}]' "$work/comments.json" > "$work/c.json" \
    && mv "$work/c.json" "$work/comments.json"
}
reset() { pr; checks success; reviews new; echo '[]' > "$work/threads.json"; echo '[]' > "$work/comments.json"; }
labeled() { # labeled <説明> <期待: 付ける、外す、なし> [期待する終了コード]
  : > "$work/log"
  bash "$scripts/update-pr-ready.sh" > "$work/out" 2>&1
  local status=$? got=なし
  grep -q -- "--add-label PR_確認待ち" "$work/log" && got=付ける
  grep -q -- "--remove-label PR_確認待ち" "$work/log" && got=外す
  check "$1" "${3:-0}/$2" "$status/$got"
}

echo "--- レビューしてよいか"
reset; labeled "CI が成功し、今の版をレビュー済みで、指摘がなければ付ける" 付ける
pr '.[0].isDraft = true'; labeled "下書きには付けない" なし
pr '.[0].isDraft = true | .[0].labels = [{name: "PR_確認待ち"}]'; labeled "下書きにしたら外す" 外す
pr '.[0].mergeable = "CONFLICTING" | .[0].labels = [{name: "PR_確認待ち"}]'; labeled "main と競合したら外す" 外す
pr '.[0].mergeable = "CONFLICTING"'; labeled "main と競合している PR には付けない" なし
pr '.[0].mergeable = "UNKNOWN"'; labeled "競合しているか分からないときは、競合していないとみなす" 付ける
reset; checks failure; labeled "CI が失敗していれば付けない" なし
pr '.[0].labels = [{name: "PR_確認待ち"}]'; labeled "CI が失敗したら外す" 外す
checks; labeled "今の版の CI がなければ外す" 外す
checks success failure; labeled "やり直した CI が失敗したら外す（最後に始まった実行を使う）" 外す
checks failure success; labeled "やり直した CI が成功すれば、そのまま" なし
reset; reviews old; labeled "今の版の AI レビューが終わっていなければ付けない" なし
reviews a b; labeled "自動のレビューが上限に達していれば、今の版を見ていなくても付ける" 付ける
reviews a b:manual; labeled "手動の実行のレビューは、上限の回数に数えない" なし
reset; reviews; pr '.[0].headRefName = "ai/issue-5-1"'; labeled "自動実装が作ったばかりの PR も、AI レビューを待つ" なし
reset; reviews; pr '.[0].author.login = "app/dependabot"'; labeled "Dependabot の PR は、AI レビューを待たずに付ける" 付ける
pr '.[0].author.login = "app/dependabot" | .[0].isDraft = true'; labeled "Dependabot の PR も、下書きには付けない" なし

echo "--- 指摘への返信"
reset; thread false kakehashi-reviewer:Bot; labeled "返信していない AI の行への指摘があれば付けない" なし
reset; thread false kakehashi-reviewer:Bot kakehashi-ai:Bot; labeled "最後に kakehashi-ai が返信していれば付ける" 付ける
reset; thread false kakehashi-reviewer:Bot kakehashi-ai:Bot o:User; labeled "AI の返信の後に人間が書いていれば付けない" なし
reset; thread false kakehashi-reviewer:Bot "o:User:Claude Code からの返信です。対応しました"; labeled "人間のアカウントで投稿した Claude の行への返信も数える" 付ける
reset; thread false kakehashi-reviewer:Bot "o:User:対応しました"; labeled "持ち主の、Claude の返信ではない行へのコメントは数えない" なし
reset; thread false kakehashi-reviewer:Bot "stranger:User:Claude Code からの返信です。"; labeled "知らない人が書いた Claude の返信は信用しない" なし
reset; thread true kakehashi-reviewer:Bot; labeled "解決済みの指摘は数えない" 付ける
reset; thread false o:User; labeled "人間の指摘は、人間が見るので数えない" 付ける
reset; thread false kakehashi-reviewer:User; labeled "bot と同じ名前の人の指摘は数えない" 付ける
reset; reviews new:body; labeled "返信していない、差分にない行への指摘があれば付けない" なし
comment kakehashi-ai[bot] Bot "x <!-- ai-fix:review-55 -->"; labeled "kakehashi-ai が返信していれば付ける" 付ける
reset; reviews new:body; comment o User "Claude Code からの返信です。 <!-- ai-fix:review-55 -->"; labeled "人間のアカウントで投稿した Claude の返信も数える" 付ける
reset; reviews new:body; comment stranger User "<!-- ai-fix:review-55 -->"; labeled "知らない人が書いた HTML コメントは信用しない" なし
reset; reviews new:body; comment o User "<!-- ai-fix:review-55 -->"; labeled "持ち主の、Claude の返信ではないコメントは数えない" なし

echo "--- 付け外し"
reset; pr '.[0].labels = [{name: "PR_確認待ち"}]'; labeled "付いていれば、もう一度は付けない" なし
reset; pr '.[0].isCrossRepository = true'; labeled "fork の PR は調べない" なし
reset; FAIL_EDIT=1 bash "$scripts/update-pr-ready.sh" > "$work/out" 2>&1; check "付けられなければ、終了コード 1 にする" 1 "$?"
reset; pr '.[0].labels = [{name: "PR_確認待ち"}]'; FAIL_READ=1 labeled "GitHub から読み取れなければ、ラベルを外さずに終了コード 1 にする" なし 1
reset; FAIL_READ=1 labeled "GitHub から読み取れなければ、ラベルを付けない" なし 1
echo '[]' > "$work/prs.json"; labeled "開いている PR がなければ何もしない" なし

echo "--- 人間が見るか、見なくてよいか"
small() { # small [PR に付いているラベル] : 影響が小さく、AI レビューの指摘がない PR
  reset; pr ".[0].author.login = \"app/kakehashi-ai\" | .[0].labels = [\"${1:-}\" | select(. != \"\") | {name: .}]"
  jq -n '[{user: {login: "kakehashi-reviewer[bot]"}, commit_id: "new", submitted_at: "2026-01-01T00:00:00Z", body: "## AI レビュー（1回目）: 指摘なし"}]' > "$work/reviews.json"
}
chosen() { # chosen <説明> <期待するラベルの操作> <期待する found> [期待する終了コード]
  local code=0
  : > "$work/log"; : > "$work/output"
  bash "$scripts/update-pr-ready.sh" > "$work/out" 2>&1 || code=$?
  check "$1" "$2|found=$3|${4:-0}" "$(sed 's/^pr edit 7 //' "$work/log" | paste -sd' ')|$(cat "$work/output")|$code"
}
export CHANGED=docs/a.md
small; chosen "影響が小さく、指摘がなければ、確認不要を付けてマージのジョブを動かす" "--add-label PR_確認不要" true
small PR_確認不要; chosen "もう付いていても、マージのジョブを動かす" "" true
small PR_確認待ち; chosen "人間が見る必要がなくなったら、付け替える" "--remove-label PR_確認待ち --add-label PR_確認不要" true
CHANGED=mise.toml; small PR_確認不要; chosen "人間が見る必要ができたら、付け替え、マージのジョブを動かさない" "--remove-label PR_確認不要 --add-label PR_確認待ち" false
CHANGED=docs/a.md; small PR_確認不要; checks failure; chosen "CI が失敗したら、確認不要も外す" "--remove-label PR_確認不要" false
small PR_確認不要; thread false kakehashi-reviewer:Bot kakehashi-ai:Bot; chosen "解決していない会話があれば、人間が見る PR に変える" "--remove-label PR_確認不要 --add-label PR_確認待ち" false
small PR_確認待ち; thread true kakehashi-reviewer:Bot kakehashi-ai:Bot; chosen "会話をすべて解決したら、確認不要に戻す" "--remove-label PR_確認待ち --add-label PR_確認不要" true
small; HUMAN_TASKS=failure chosen "マージ前に人間がする作業が残っていれば、人間が見る PR にする" "--add-label PR_確認待ち" false
small; FAIL_JUDGE=1 chosen "判定を読み取れなければ、人間が見る PR にして失敗する" "--add-label PR_確認待ち" false 1
small; FAIL_EDIT=1 chosen "ラベルを付けられなければ、マージのジョブを動かさずに失敗する" "" false 1
CHANGED=mise.toml; small PR_AI対応不可; chosen "指摘への対応が終わったら、AI対応不可を外して付ける" "--remove-label PR_AI対応不可 --add-label PR_確認待ち" false
small PR_AI対応不可; checks failure; chosen "CI が失敗している間は、AI対応不可を残す" "" false
small PR_AI対応不可; thread false kakehashi-reviewer:Bot; chosen "CI が成功しても、返信していない AI の指摘があれば、AI対応不可を残す" "" false
small PR_AI対応不可; reviews old; chosen "CI が成功し、指摘が残っていなければ、AI レビューを待たずに AI対応不可を外す" "--remove-label PR_AI対応不可" false
small PR_AI対応不可; FAIL_READ=1 chosen "GitHub から読み取れなければ、AI対応不可を残して失敗する" "" false 1
unset CHANGED

echo "--- 残った作業中のラベルの片付け"
cleared() { # cleared <説明> <付いているラベル> <期待する操作> [期待する終了コード]
  local code=0
  reset; pr ".[0].labels = [{name: \"$2\"}]"; : > "$work/log"
  bash "$scripts/clear-working-labels.sh" > "$work/out" 2>&1 || code=$?
  check "$1" "$3|${4:-0}" "$(sed 's/^pr edit 7 //' "$work/log" | paste -sd' ')|$code"
}
cleared "この処理を動かしている実行のほかに動いていなければ、レビュー中を外す" PR_AIレビュー中 "--remove-label PR_AIレビュー中"
cleared "AI が動いていなければ、修正中を外す" PR_AI修正中 "--remove-label PR_AI修正中"
RUNNING="ai-review.yml:（feat/a）" cleared "同じブランチの AI レビューが動いているか、順番を待っていれば、残す" PR_AIレビュー中 ""
RUNNING="ai-review.yml:（#7）" cleared "番号を指定した AI レビューが動いていれば、残す" PR_AIレビュー中 ""
RUNNING="ai-review.yml:（#70）" cleared "ほかの番号の PR のレビューなら、外す" PR_AIレビュー中 "--remove-label PR_AIレビュー中"
RUNNING="ai-review.yml:（feat/a-2）" cleared "名前の似たブランチのレビューなら、外す" PR_AIレビュー中 "--remove-label PR_AIレビュー中"
RUNNING="ai-fix.yml:（feat/a）" cleared "自動修正が動いていれば、残す" PR_AI修正中 ""
RUNNING="ai-resolve-conflict.yml:（#7）" cleared "競合の解消が動いていれば、残す" PR_AI修正中 ""
RUNNING="ai-fix.yml:（feat/a）" cleared "別の種類の作業が動いていても、外す" PR_AIレビュー中 "--remove-label PR_AIレビュー中"
cleared "ほかのラベルには触らない" PR_確認待ち ""
FAIL_READ=1 cleared "動いているかを読み取れなければ、外さずに失敗する" PR_AIレビュー中 "" 1
FAIL_EDIT=1 cleared "外せなければ、失敗する" PR_AI修正中 "" 1

echo "--- ai-review.yml との食い違い"
for name in REVIEWER MAX_REVIEWS MANUAL_MARKER; do
  check "$name が ai-review.yml と同じ" "$(grep -m1 -E "^ +${name}:" "$workflows/ai-review.yml" | sed 's/^ *//')" "$(grep -m1 -E "^ +${name}:" "$workflows/pr-ready.yml" | sed 's/^ *//')"
done

echo "--- 作業中のラベルの付け外し"
job() { sed -n "/^  $2:\$/,/^  [a-z-]*:\$/p" "$workflows/$1.yml"; } # job <ワークフロー> <ジョブ>
for pair in ai-review:REVIEWING_LABEL ai-fix:FIXING_LABEL ai-resolve-conflict:FIXING_LABEL; do
  file="${pair%%:*}" name="${pair##*:}"
  check "$file のラベルの名前が pr-ready.yml と同じ" "$(grep -m1 -E "^ +${name}:" "$workflows/pr-ready.yml" | sed 's/^ *//')" "$(grep -m1 -E "^ +${name}:" "$workflows/$file.yml" | sed 's/^ *//')"
  check "$file が、始めに付けて、失敗しても外す" "1/1/1" \
    "$(job "$file" mark-working | grep -cF -- "--add-label \"\$$name\"")/$(job "$file" unmark-working | grep -cF clear-working-labels.sh)/$(job "$file" unmark-working | grep -c 'if: always()')"
  check "$file の実行の名前が、（ブランチか #番号）で終わる" 1 "$(grep -E "^run-name: " "$workflows/$file.yml" | grep -E "（(#[$][{][{] [^}]+ [}][}]|[$][{][{] [^}]+[|][|] format\(.#[{]0[}]., [^}]+[}][}])）$" | wc -l)"
  check "$file が、付けるジョブと、書き込むジョブが終わってから外す" 1 "$(job "$file" unmark-working | grep -cE 'needs: .*mark-working, .*publish')"
done
check "終わった PR から、作業中のラベルも外す" 1 "$(grep 'STATE_LABELS:' "$workflows/pr-ready.yml" | grep -F PR_AIレビュー中 | grep -cF PR_AI修正中)"

echo "--- push の後に、古いラベルを外すきっかけ"
check "競合の確認が、CI の開始で動く" 1 "$(grep -A1 -xF '    workflows: [CI]' "$workflows/pr-conflict-scan.yml" | grep -cxF '    types: [requested]')"
check "競合の確認が終わると、ラベルを調べ直す" 1 "$(grep -A1 -F "$(sed -n 's/^name: //p' "$workflows/pr-conflict-scan.yml")" "$workflows/pr-ready.yml" | grep -cxF '    types: [completed]')"

if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
