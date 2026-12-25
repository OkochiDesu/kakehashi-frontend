#!/usr/bin/env bash
# pr-conflict-scan/ のスクリプトと、pr-conflict-scan.yml と ai-resolve-conflict.yml の間の決めごとを試す。
#
# 目的
#   実際の PR で試すと、ラベルやコメントが残り、Claude の利用枠を使う。
#   何も書き込まずに、PR の選び方とラベルの付け外しが壊れていないかを数秒で確かめる。
#   2つのワークフローはイベントだけでつながるので、名前や中身が食い違っても、動かすまで気づけない。その食い違いも見つける。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換える
#     2. 場面ごとにスクリプトを動かし、期待する結果と比べる
#     3. ワークフローとスクリプトの間で、同じでなければならない部分を比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/pr-conflict-scan/tests/test-pr-conflict-scan.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows="$scripts/../../workflows"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GH_REPO=owner/r GITHUB_REPOSITORY_OWNER=owner LABEL=PR_競合あり WORK="$work" RUNNER_TEMP="$work/tmp" GITHUB_OUTPUT="$work/output"
export MERGEABLE_TRIES=3 MERGEABLE_WAIT=0
mkdir -p "$work/bin" "$work/tmp"
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。$WORK のファイルを応答として返し、書き込みの内容は $WORK/log に残す。
# $WORK/unknown に数を書くと、その回数だけ、競合しているかを UNKNOWN で返す。
# 版ごとの CI を始めた人は $WORK/pusher-<版> に書く（なければ持ち主。中身が空なら CI がない）
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
prs() {
  local n=0
  [ -f "$WORK/unknown" ] && n=$(cat "$WORK/unknown")
  if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$WORK/unknown"; jq 'map(.mergeable = "UNKNOWN")' "$WORK/prs.json"; else cat "$WORK/prs.json"; fi
}
case "$*" in
  "pr list"*) echo "$*" >> "$WORK/queries"; prs ;;
  "pr view "*" --json number,"*) echo "$*" >> "$WORK/queries"; prs | jq '.[0]' ;;
  "api repos/owner/r/commits/main --jq .sha") echo mainsha ;;
  *"/actions/runs?head_sha="*)
    sha=$(sed -E 's#.*head_sha=([^&]+).*#\1#' <<< "$*")
    if [ -f "$WORK/pusher-$sha" ]; then cat "$WORK/pusher-$sha"; else echo owner; fi ;;
  *"/files?"*) cat "$WORK/files-$(sed -E 's#.*/pulls/([0-9]+)/files.*#\1#' <<< "$*").json" ;;
  "pr comment"*) { echo ">>> pr comment $2"; cat "${@: -1}"; } >> "$WORK/log" ;;
  "pr edit"*) echo ">>> $*" >> "$WORK/log" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"
has() { if grep -qF -- "$1" "$work/log"; then echo あり; else echo なし; fi; }

echo "--- 競合している PR の選び方"
# pr <番号> <競合> <作った人> [ラベル]: PR を1つ足す
pr() {
  jq --argjson n "$1" --arg m "$2" --arg a "$3" --arg l "${4:-}" '. + [{number: $n, state: "OPEN", baseRefName: "main", headRefName: "ai/b\($n)",
    headRefOid: "sha\($n)", isCrossRepository: false, author: {login: $a}, mergeable: $m, labels: (if $l == "" then [] else [{name: $l}] end)}]' \
    "$work/prs.json" > "$work/p.json" && mv "$work/p.json" "$work/prs.json"
  echo '[{"filename": "src/a.kt"}]' > "$work/files-$1.json"
}
scan() { # scan <説明> <イベント> <期待する終了コード>
  : > "$work/log"; : > "$work/output"; : > "$work/queries"
  GITHUB_EVENT_NAME="$2" bash "$scripts/scan-conflicts.sh" > "$work/out" 2>&1
  check "$1" "$3" "$?"
}
selected() { sed -n 's/^resolve=//p' "$work/output" | jq -c 'map(.pr)'; }
reset() { echo '[]' > "$work/prs.json"; rm -f "$work/unknown"; }

reset
pr 1 CONFLICTING app/kakehashi-ai
pr 2 CONFLICTING app/kakehashi-ai; echo '[{"filename": ".github/workflows/ci.yml"}]' > "$work/files-2.json"
pr 3 CONFLICTING someone
pr 4 CONFLICTING app/dependabot
pr 5 CONFLICTING app/kakehashi-ai PR_競合あり
pr 6 MERGEABLE app/kakehashi-ai PR_競合あり
pr 7 MERGEABLE someone
pr 8 CONFLICTING someone PR_競合あり
pr 9 CONFLICTING app/kakehashi-ai; echo '[{"filename": "docs/a.md", "previous_filename": ".claude/settings.json"}]' > "$work/files-9.json"
pr 10 CONFLICTING app/kakehashi-ai; echo '[{"filename": "CLAUDE.md"}, {"filename": ".github/scripts/ci/check-docs.sh"}]' > "$work/files-10.json"
scan "main への push で、開いている PR をすべて調べる" push 0
check "AI が作った PR のうち、Claude に変えさせないファイルを変えないものだけを解消させる（ほかの設定は変えてよい）" "[1,10]" "$(selected)"
check "解消させる PR の版とブランチと、main の版を渡す" '{"pr":1,"sha":"sha1","branch":"ai/b1","main":"mainsha"}' \
  "$(sed -n 's/^resolve=//p' "$work/output" | jq -c '.[0]')"
check "Claude に変えさせないファイルを変える PR には、ラベルを付けて理由を書く" "あり/あり" "$(has ">>> pr edit 2 --add-label PR_競合あり")/$(has 'AI に変更させないファイル（`.github/workflows/ci.yml`）')"
check "名前を変えて一覧から外した PR も、変えさせないファイルを変える PR とみなす" あり "$(has ">>> pr edit 9 --add-label PR_競合あり")"
check "人間が作った PR には、ラベルを付けて理由を書く" "あり/あり" "$(has ">>> pr edit 3 --add-label PR_競合あり")/$(has "kakehashi-ai[bot] が作った PR ではないため")"
check "Dependabot の PR には何もしない" なし "$(has "pr edit 4")"
check "ラベルが付いている PR には、もう一度知らせない" "なし/なし" "$(has "pr edit 8")/$(has "pr comment 8")"
check "競合が解消した PR から、ラベルを外す" あり "$(has ">>> pr edit 6 --remove-label PR_競合あり")"
check "競合していない、ラベルのない PR は変えない" なし "$(has "pr edit 7")"
check "前に解消できなかった AI の PR は、自動ではやり直さない" なし "$(has "pr edit 5")"
check "知らせるコメントに、ラベルが外れる条件を書く" 3 "$(grep -c "ラベル「PR_競合あり」は自動で外れます" "$work/log")"

reset; pr 5 CONFLICTING app/kakehashi-ai PR_競合あり
PR_NUMBER=5 scan "手動の実行では、指定した PR だけを調べる" workflow_dispatch 0
check "手動の実行では、前に解消できなかった PR も解消させる" "[5]" "$(selected)"
check "手動の実行では、番号で PR を読む" 1 "$(grep -c "^pr view 5 " "$work/queries")"

reset; pr 1 CONFLICTING app/kakehashi-ai
HEAD_BRANCH=ai/b1 scan "CI の開始では、そのブランチの PR だけを調べる" workflow_run 0
check "ブランチで PR を探す" 1 "$(grep -c -- "--head ai/b1" "$work/queries")"

reset; pr 1 CONFLICTING app/kakehashi-ai; echo 2 > "$work/unknown"
scan "GitHub が計算し終えていなければ、待って集め直す" push 0
check "計算し終えたら、その結果を使う" "3/[1]" "$(wc -l < "$work/queries" | tr -d ' ')/$(selected)"
echo 5 > "$work/unknown"
scan "上限まで集め直しても分からなければ、何もせずに終わる" push 0
check "上限の回数だけ集め、何も選ばない" "3/[]/" "$(wc -l < "$work/queries" | tr -d ' ')/$(selected)/$(cat "$work/log")"

reset; pr 1 CONFLICTING app/kakehashi-ai; pr 2 CONFLICTING app/kakehashi-ai; pr 3 CONFLICTING app/kakehashi-ai
echo "kakehashi-ai[bot]" > "$work/pusher-sha1"; echo someone > "$work/pusher-sha2"; : > "$work/pusher-sha3"
scan "今の版の CI を始めた人を確かめる" push 0
check "持ち主か kakehashi-ai[bot] が push した版だけを解消させる" "[1]" "$(selected)"
check "ほかの人が push した版には、ラベルを付けて理由を書く" "あり/あり" "$(has ">>> pr edit 2 --add-label PR_競合あり")/$(has "リポジトリの持ち主か kakehashi-ai[bot] ではないため")"
check "CI がまだない版には何もしない（CI の開始で調べ直す）" なし "$(has "pr edit 3")"
rm -f "$work"/pusher-*

echo "--- ワークフローの間の決めごと"
scan_yml="$workflows/pr-conflict-scan.yml"
resolve_yml="$workflows/ai-resolve-conflict.yml"
sent=$(grep -oE 'event_type: "[a-z-]+"' "$scan_yml" | sed -E 's/.*"(.*)"/\1/')
received=$(grep -oE 'types: \[[a-z-]+\]' "$resolve_yml" | sed -E 's/.*\[(.*)\]/\1/')
check "送るイベントの名前と、受けるイベントの名前が同じ" "$sent" "$received"
# 送る中身の項目を取り出し、受ける側がそれぞれを確かめているか調べる
keys=$(grep -oE 'client_payload: \{[a-z, ]+\}' "$scan_yml" | sed -E 's/.*\{(.*)\}/\1/; s/, /\n/g')
check "送る中身は pr、sha、branch、main" "pr sha branch main" "$(paste -sd' ' <<< "$keys")"
missing=""
while IFS= read -r key; do
  grep -qF "(.${key} | type)" "$resolve_yml" || missing="$missing $key"
done <<< "$keys"
check "受ける側が、送る中身の項目をすべて確かめる" "" "$missing"
check "scan-conflicts.sh が書く項目は、送る中身と同じ" "$(paste -sd' ' <<< "$keys")" \
  "$(sed -n 's/^resolve=//p' "$work/output" | jq -r '.[0] | keys_unsorted | join(" ")')"
label() { grep -oE '^  LABEL: .*' "$1"; }
check "ラベルの名前は、2つのワークフローで同じ" "$(label "$scan_yml")" "$(label "$resolve_yml")"
[ -n "$sent" ] && [ -n "$keys" ] && [ -n "$(label "$scan_yml")" ]
check "比べる部分を取り出せている" 0 "$?"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
