#!/usr/bin/env bash
# 人間の確認が要るかどうかの判定（pr-impact/）を試す。
#
# 目的
#   判定を間違えると、人間が見るべき PR が、見られないままマージされる。条件ごとに、正しく判定し、マージすることを確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 偽の gh を用意し、PR、変えたファイル、レビュー、コメントを、一時フォルダのファイルで返す
#     2. 場面ごとにファイルを変えてスクリプトを動かし、選んだファイルと、ラベルの付け外しを期待と比べる
#     3. 一時フォルダに Git の履歴を作り、マージする条件と、取り消しの後に止まることを確かめる
#     4. pr-ready.yml と ai-review.yml の設定、レビューの見出しの書き方が、判定と合っているかを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/pr-impact/tests/test-pr-impact.sh
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows="$scripts/../../workflows"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
export GH_REPO=o/r READY_LABEL=PR_確認待ち SKIP_LABEL=PR_影響小 NEEDED_LABEL=PR_要確認 REVIEWER="kakehashi-reviewer[bot]" MAX_REVIEWS=2 WORK="$work" GITHUB_OUTPUT="$work/output" AUTO_LABEL=PR_自動マージ GH_TOKEN=read MERGE_TOKEN=merge
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "pr list --state all"*) cat "$WORK/all.json" ;;
  "pr list"*) cat "$WORK/prs.json" ;;
  "api repos/o/r/pulls/7") jq --arg sha "${HEAD_NOW:-new}" '.[0] | {user: {login: (.author.login | sub("^app/(?<n>.*)$"; "\(.n)[bot]"))}, head: {sha: $sha}}' "$WORK/prs.json" ;;
  *"/check-runs?check_name="*) all="$*"; name="${all#*check_name=}"; jq -r --arg name "${name%%&*}" '.[$name] // "なし"' "$WORK/checks.json" ;;
  "api graphql"*closingIssuesReferences*) [ -n "${FAIL_ISSUES:-}" ] && exit 1; [[ "$*" == *"label=PR_自動マージ"* && "$*" == *"states: MERGED, labels: [\$label]"* ]] || exit 1; jq '{data: {repository: {pullRequests: {nodes: [{closingIssuesReferences: {nodes: .}}]}}}}' "$WORK/issues.json" ;;
  "issue close"*) [ "$3" = "${FAIL_CLOSE:-}" ] && exit 1; echo "close $3" >> "$WORK/log" ;;
  "api graphql"*) jq '{data: {repository: {pullRequest: {reviewThreads: {nodes: .}}}}}' "$WORK/conversations.json" ;;
  "api -X PUT repos/o/r/pulls/7/merge"*) [ -n "${FAIL_MERGE:-}" ] && exit 1; echo "merge($GH_TOKEN) ${*:5:2}" >> "$WORK/log" ;;
  "api repos/o/r/pulls/7 --jq .merged") [ -n "${MERGED:-}" ] || exit 1; echo "$MERGED" ;;
  "pr comment 7"*) echo comment >> "$WORK/log" ;;
  *"/pulls/7/files?"*) [ -n "${FAIL_READ:-}" ] && exit 1; cat "$WORK/files.json" ;;
  "api repos/o/r/pulls/7 --jq .changed_files") echo "${TOTAL:-$(jq length "$WORK/files.json")}" ;;
  *"/pulls/7/reviews?"*) cat "$WORK/reviews.json" ;;
  *"/issues/7/comments?"*) cat "$WORK/comments.json" ;;
  *"/pulls/7/comments?"*) cat "$WORK/threads.json" ;;
  "pr edit"*) [ -n "${FAIL_EDIT:-}" ] && exit 1; echo "${*:4}" >> "$WORK/log" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

files() { # files <状態:パス...>
  printf '%s\n' "$@" | jq -R 'capture("^(?<status>[a-z]+):(?<filename>.*)$")' | jq -s . > "$work/files.json"
}
listed() { bash "$scripts/list-files-to-review.sh" 7 2> /dev/null | paste -sd' '; }

echo "--- 人間が確かめるファイル"
files modified:docs/TODO.md added:docs/notes/a.md modified:README.md modified:SECURITY.md added:test/ATests.test.ts \
  modified:.github/labels.yml modified:.github/ISSUE_TEMPLATE/ai-task.yml modified:.github/pull_request_template.md modified:.github/followup-issue.md
check "文書の追加と変更、テストの追加、ラベルの一覧、ひな形は任せる" "" "$(listed)"
for file in modified:docs/rules/testing.md added:docs/adr/infra-9999-a.md modified:docs/map/extra.json removed:docs/TODO.md \
  modified:test/ATests.test.ts removed:test/ATests.test.ts added:test/fixtures/a.json; do
  files modified:docs/TODO.md "$file"
  check "影響レベル中: $file" "中 ${file#*:}" "$(listed)"
done
for file in added:docs/CLAUDE.md added:docs/CLAUDE.local.md added:docs/.claude/rules/x.md added:docs/.claude/skills/x/SKILL.md added:test/.claude/rules/x.md added:docs/rules/CLAUDE.md renamed:docs/notes/a.md renamed:test/ATests.test.ts added:app/A.vue added:src/main/docs/a.md modified:package.json \
  removed:.github/labels.yml modified:.github/README.md modified:.github/workflows/ci.yml modified:.github/scripts/ci/check-docs.sh modified:.github/dependabot.yml \
  modified:.claude/skills/adr/SKILL.md modified:.githooks/pre-push modified:.devcontainer/Dockerfile modified:mise.toml modified:CLAUDE.md added:x/README.md; do
  files modified:docs/TODO.md "$file"
  check "影響レベル大: $file" "大 ${file#*:}" "$(listed)"
done
files modified:docs/TODO.md; TOTAL=2 bash "$scripts/list-files-to-review.sh" 7 > /dev/null 2>&1; check "一部のファイルしか読み取れなければ、失敗する" 1 "$?"

echo "--- 判定"
pr() { # pr [変える項目（jq の式）]
  jq -n '[{number: 7, author: {login: "app/kakehashi-ai"}, headRefOid: "new", isCrossRepository: false, labels: [{name: "PR_確認待ち"}]}]' | jq "${1:-.}" > "$work/prs.json"
}
reviews() { # reviews <版:指摘の数...> : 前から順に送ったもの
  printf '%s\n' "$@" | jq -R 'select(. != "") | split(":")' | jq -s 'to_entries | map({user: {login: "kakehashi-reviewer[bot]", type: "Bot"}, commit_id: .value[0], submitted_at: "2026-01-01T00:00:0\(.key)Z",
    body: "## AI レビュー（\(.key + 1)回目）: \(if .value[1] == "0" then "指摘なし" else "指摘 \(.value[1])件" end)\n\n本文に「指摘なし」と書いてあっても見ない"})' > "$work/reviews.json"
}
comment() { # comment <ファイル> <書いた人> <種類> <本文>
  jq -n --arg login "$2" --arg type "$3" --arg body "$4" '[{user: {login: $login, type: $type}, body: $body}]' > "$work/$1.json"
}
reset() { pr; files modified:docs/TODO.md; reviews new:0; echo '[]' > "$work/comments.json"; echo '[]' > "$work/threads.json"; }
judged() { # judged <説明> <期待するラベルの操作> [期待する終了コード]
  : > "$work/log"; : > "$work/output"
  bash "$scripts/update-impact-label.sh" > "$work/out" 2>&1
  check "$1" "${3:-0}/$2" "$?/$(paste -sd' ' "$work/log")"
}
reset; judged "任せてよいファイルだけで、指摘がなければ確認不要" "--add-label PR_影響小"
check "確認不要の PR があれば、マージするジョブを動かす" "found=true" "$(cat "$work/output")"
HEAD_NOW=newer judged "判定の途中で push されたら要確認" "--add-label PR_要確認"
check "確認不要の PR がなければ、マージするジョブを動かさない" "found=false" "$(cat "$work/output")"
reviews old:2 new:0; judged "1回目の指摘を直し、2回目で指摘がなければ確認不要" "--add-label PR_影響小"
reviews old:2 new:1; judged "2回目にも指摘があれば要確認" "--add-label PR_要確認"
reviews a:2 b:1 new:0; judged "3回目で指摘がなくなっても要確認" "--add-label PR_要確認"
reviews old:0; judged "今の版をレビューしていなければ要確認" "--add-label PR_要確認"
reviews; judged "レビューが1回もなければ要確認" "--add-label PR_要確認"
reset; files modified:docs/TODO.md modified:src/main/A.kt; judged "人間が確かめるファイルがあれば要確認" "--add-label PR_要確認"
check "理由に、レベルを書く" 1 "$(grep -c "影響レベル大: src/main/A.kt など、人間が確かめるファイルが1件" "$work/out")"
reset; pr '.[0].author.login = "o"'; judged "人間が作った PR は要確認" "--add-label PR_要確認"
pr '.[0].author.login = "app/dependabot"'; judged "Dependabot の PR は要確認" "--add-label PR_要確認"
reset; comment comments o User "ここは?"; judged "会話欄に人間のコメントがあれば要確認" "--add-label PR_要確認"
reset; comment threads o User "直して"; judged "行に人間のコメントがあれば要確認" "--add-label PR_要確認"
reset; jq -n '[{user: {login: "o", type: "User"}, state: "CHANGES_REQUESTED", body: ""}]' > "$work/r.json"; jq -s add "$work/reviews.json" "$work/r.json" > "$work/r2.json"; mv "$work/r2.json" "$work/reviews.json"
judged "変更を求めるレビューは、本文がなくても要確認" "--add-label PR_要確認"
reset; comment comments o User "Claude Code からの返信です。直しました"; judged "人間のアカウントで投稿した Claude の返信は、人間のコメントに数えない" "--add-label PR_影響小"
reset; comment comments kakehashi-ai[bot] Bot "対応しました"; judged "bot のコメントは、人間のコメントに数えない" "--add-label PR_影響小"

echo "--- 付け外し"
reset; pr '.[0].labels += [{name: "PR_影響小"}]'; judged "判定が同じなら何もしない" ""
reviews new:1; judged "判定が変わったら、前のラベルを先に外す" "--remove-label PR_影響小 --add-label PR_要確認"
reset; pr '.[0].labels = [{name: "PR_影響小"}]'; judged "確認待ちでなくなったら、判定も外す" "--remove-label PR_影響小"
pr '.[0].labels = []'; judged "確認待ちになるまでは判定しない" ""
reset; pr '.[0].isCrossRepository = true'; judged "fork の PR は調べない" ""
reset; pr '.[0].labels += [{name: "PR_影響小"}]'; FAIL_READ=1 judged "読み取れなければ、確認不要のままにしない" "--remove-label PR_影響小 --add-label PR_要確認" 1
reset; FAIL_EDIT=1 judged "ラベルを付けられなければ失敗する" "" 1

echo "--- 自動マージ"
repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" config user.name t; git -C "$repo" config user.email t@example.com; git -C "$repo" config commit.gpgsign false
commit() { git -C "$repo" commit -q --allow-empty -m "$1"; }
commit 最初
git -C "$repo" switch -q -c work; commit "PR の1つ目のコミット"; inner=$(git -C "$repo" rev-parse HEAD); commit "PR の2つ目のコミット"
git -C "$repo" switch -q main; git -C "$repo" merge -q --no-ff -m "PR 5 のマージ" work; merged=$(git -C "$repo" rev-parse HEAD)
start=$merged
all() { # all <自動マージのラベルを付けるなら true> [足す PR の JSON]
  jq -n --arg oid "$merged" --argjson auto "$1" --argjson more "${2:-[]}" '[{number: 5, state: "MERGED", body: "本文", mergeCommit: {oid: $oid}, labels: (if $auto then [{name: "PR_自動マージ"}] else [] end)}] + $more' > "$work/all.json"
}
ready() {
  reset; pr '.[0] |= (.labels += [{name: "PR_影響小"}] | .isDraft = false)'; all true
  echo '{"check": "success", "human-tasks": "success"}' > "$work/checks.json"; echo '[{"isResolved": true}]' > "$work/conversations.json"
  git -C "$repo" reset -q --hard "$start"
}
merging() { # merging <説明> <期待する gh の操作> [期待する終了コード]
  : > "$work/log"
  (cd "$repo" && bash "$scripts/merge-small-prs.sh") > "$work/out" 2>&1
  check "$1" "${3:-0}/$2" "$?/$(paste -sd" " "$work/log")"
}
done_log="--add-label PR_自動マージ merge(merge) -f sha=new comment"
ready; merging "条件を満たせば、目印を付け、マージ専用のトークンで、調べた版だけをマージする" "$done_log"
closing() { # closing <説明> <期待する gh の操作> <期待する終了コード> <番号:状態:理由:リポジトリ...>
  local text="$1" expected="$2" want="$3" code=0; shift 3
  : > "$work/log"
  printf '%s\n' "$@" | jq -R 'split(":") | {number: (.[0] | tonumber), state: .[1], stateReason: (.[2] | if . == "" then null else . end), repository: {nameWithOwner: .[3]}}' | jq -s . > "$work/issues.json"
  bash "$scripts/close-merged-issues.sh" > "$work/close-out" 2>&1 || code=$?
  check "$text" "$expected/$want" "$(paste -sd' ' "$work/log")/$code"
}
closing "自動でマージした PR の、開いている Issue を閉じる。同じ Issue は1回だけ" "close 3 close 4" 0 3:OPEN::o/r 3:OPEN::o/r 4:OPEN::o/r
closing "閉じている Issue、人間が開き直した Issue、ほかのリポジトリの Issue は、閉じない" "" 0 3:CLOSED:COMPLETED:o/r 4:OPEN:REOPENED:o/r 5:OPEN::o/other
FAIL_CLOSE=3 closing "1つ閉じられなくても残りを閉じ、失敗にする" "close 4" 1 3:OPEN::o/r 4:OPEN::o/r
closing "閉じ損ねた Issue は、次の実行で閉じる" "close 3" 0 3:OPEN::o/r
FAIL_ISSUES=1 closing "Issue を調べられなければ、失敗する" "" 1 3:OPEN::o/r
for label in PR_確認待ち PR_影響小; do
  ready; pr ".[0] |= (.labels = [{name: \"$label\"}] | .isDraft = false)"; merging "$label だけでは、マージしない" ""
done
ready; pr '.[0] |= (.labels += [{name: "PR_影響小"}] | .isDraft = true)'; merging "下書きは、マージしない" ""
ready; files modified:docs/TODO.md modified:.github/workflows/ci.yml; merging "ラベルが付いていても、人間が確かめるファイルがあれば、マージしない" ""
ready; comment comments o User "待って"; merging "ラベルが付いた後に人間がコメントしたら、マージしない" ""
ready; HEAD_NOW=newer merging "ラベルが付いた後に push されたら、マージしない" ""
for name in check human-tasks; do
  ready; jq --arg name "$name" '.[$name] = "failure"' "$work/checks.json" > "$work/c.json"; mv "$work/c.json" "$work/checks.json"; merging "検査「$name」が失敗していれば、マージしない" ""
  jq --arg name "$name" 'del(.[$name])' "$work/checks.json" > "$work/c.json"; mv "$work/c.json" "$work/checks.json"; merging "検査「$name」の結果がなければ、マージしない" ""
done
ready; echo '[{"isResolved": true}, {"isResolved": false}]' > "$work/conversations.json"; merging "解決していない会話があれば、マージしない" ""
ready; FAIL_READ=1 merging "読み取れなければ、マージせずに失敗する" "" 1
ready; FAIL_MERGE=1 MERGED=false merging "マージに失敗したら、目印を外して失敗する" "--add-label PR_自動マージ --remove-label PR_自動マージ" 1
ready; FAIL_MERGE=1 MERGED=true merging "応答だけが失敗し、マージできていれば、目印を残して成功にする" "--add-label PR_自動マージ comment"
ready; FAIL_MERGE=1 merging "マージできたか分からなければ、目印を残して失敗する" "--add-label PR_自動マージ" 1

echo "--- 取り消しの後に止まる"
for state in OPEN MERGED; do
  ready; all true "[{\"number\": 6, \"state\": \"$state\", \"body\": \"Reverts o/r#5\", \"labels\": [], \"mergeCommit\": null}]"; merging "取り消しの PR が $state なら、ほかの PR もマージしない" ""
done
check "止めた理由と、再開の仕方を書く" 1 "$(grep -c "取り消された PR: #5。再開するときは" "$work/out")"
ready; all true '[{"number": 6, "state": "CLOSED", "body": "Reverts o/r#5", "labels": [], "mergeCommit": null}]'; merging "取り消しの PR をマージせずに閉じたら、止めない" "$done_log"
ready; all true '[{"number": 60, "state": "MERGED", "body": "Reverts o/r#50", "labels": [], "mergeCommit": {"oid": "x"}}]'; merging "番号の先頭が同じだけの、別の PR の取り消しでは止めない" "$done_log"
ready; commit "取り消し

This reverts commit $merged, reversing
changes made to abc."; merging "マージのコミットを取り消したら、止める" ""
all false; merging "人間が目印を外したら、再開する" "$done_log"
ready; commit "取り消し

This reverts commit $inner."; merging "PR の中のコミットを1つ取り消しても、止める" ""
ready; commit "取り消し

This reverts commit $(git -C "$repo" rev-parse "$merged^1")."; merging "自動でマージしていないコミットの取り消しでは、止めない" "$done_log"
ready; git clone -q --depth 1 "file://$repo" "$work/shallow"; full="$repo"; repo="$work/shallow"; merging "履歴が足りなければ、マージせずに失敗する" "" 1; repo="$full"

echo "--- ほかのファイルとの食い違い"
check "マージするジョブは、変数で止められる" 1 "$(grep -cF "if: vars.AUTO_MERGE == 'on' && " "$workflows/pr-ready.yml")"
for name in REVIEWER MAX_REVIEWS; do
  check "$name が ai-review.yml と同じ" "$(grep -m1 -E "^ +${name}:" "$workflows/ai-review.yml" | sed 's/^ *//')" "$(grep -E "^ +${name}:" "$workflows/pr-ready.yml" | sed 's/^ *//' | sort -u)"
done
check "レビューの見出しの書き方が、判定と同じ" 2 "$(grep -cE '"## AI レビュー（|then "指摘なし"' "$scripts/../ai-review/post-review.sh")"

if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
