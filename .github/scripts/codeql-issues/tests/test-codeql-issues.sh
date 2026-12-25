#!/usr/bin/env bash
# codeql-issues/ のスクリプトを試す。
#
# 目的
#   アラートを見落とすと、脆弱性が残ったまま誰も気づかない。同じアラートで Issue を作り続けると、Issue が読まれなくなる。
#   閉じたアラートの Issue が開いたままだと、直す必要のないものに自動実装を始めてしまう。
#   何も書き込まずに、Issue を作る場面、作らない場面、閉じる場面を数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換え、アラートの一覧と、Issue の一覧を用意する
#     2. 場面ごとにスクリプトを動かし、作った Issue と閉じた Issue を期待と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/codeql-issues/tests/test-codeql-issues.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GH_REPO=o/r GITHUB_REPOSITORY_OWNER=owner WORK="$work"
mkdir -p "$work/bin"
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。アラートと Issue の一覧を返す。作った Issue は $WORK/created に「題<タブ>ラベル<タブ>担当者」で、
# 閉じた Issue は $WORK/closed に「番号<タブ>理由」で、開き直した Issue は $WORK/reopened に「番号<タブ>足したラベル」で1行ずつ残す。
# 最後に作った Issue の本文と、閉じたときのコメントも残す
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "api --paginate repos/o/r/code-scanning/alerts?tool_name=CodeQL&per_page=100")
    # ページごとに配列を出す動きをまねるため、2つに分けて出す
    jq -c '.[:1]' "$WORK/alerts.json"; jq -c '.[1:]' "$WORK/alerts.json" ;;
  "issue list"*) cat "$WORK/issues.json" ;;
  "issue create"*)
    while [ $# -gt 0 ]; do
      case "$1" in
        --title) title="$2"; shift ;;
        --body) printf '%s' "$2" > "$WORK/body.md"; shift ;;
        --label) label="$2"; shift ;;
        --assignee) assignee="$2"; shift ;;
      esac
      shift
    done
    printf '%s\t%s\t%s\n' "$title" "$label" "$assignee" >> "$WORK/created"
    ;;
  "issue close"*)
    number="$3"
    while [ $# -gt 0 ]; do
      case "$1" in
        --comment) printf '%s' "$2" > "$WORK/comment.md"; shift ;;
        --reason) reason="$2"; shift ;;
      esac
      shift
    done
    printf '%s\t%s\n' "$number" "$reason" >> "$WORK/closed"
    ;;
  "issue reopen"*) printf '%s\t' "$3" >> "$WORK/reopened" ;;
  # set-status.sh が、今の状態のラベルを読んでから付け替える
  "issue view"*) echo '{"labels":[{"name":"Issue_PR作成済み"}]}' ;;
  "issue edit"*) printf '%s\n' "$*" | sed -E 's/.*--add-label ([^ ]+).*/\1/' >> "$WORK/reopened" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

alerts() { # alerts <番号:状態:ファイル[:重大度]>...
  printf '%s\n' "$@" | jq -R 'select(. != "") | split(":")
    | {number: (.[0] | tonumber), state: .[1], html_url: "https://example.com/alert/\(.[0])",
       dismissed_reason: (if .[1] == "dismissed" then "false positive" else null end), dismissed_comment: null,
       rule: {id: "java/sql-injection", description: "SQL injection", severity: "error", security_severity_level: (.[3] // null)},
       most_recent_instance: {location: {path: .[2], start_line: 12}, message: {text: "This query depends on user input."}}}' \
    | jq -s . > "$work/alerts.json"
}
issues() { # issues <Issue の番号:状態:アラートの番号[:閉じた理由[:閉じたのは何時間前[:作成者]]]>...。アラートの番号が空なら、目印のない Issue
  printf '%s\n' "$@" | jq -R --arg now "$(date -u +%s)" 'select(. != "") | split(":")
    | {number: (.[0] | tonumber), state: .[1], stateReason: (if (.[3] // "") == "" then null else .[3] end),
       closedAt: (if (.[4] // "") != "" then (($now | tonumber) - (.[4] | tonumber) * 3600 | todate) else null end),
       author: {login: (if (.[5] // "") == "" then "app/github-actions" else .[5] end)},
       body: (if .[2] == "" then "ほかの Issue" else "本文\n\n<!-- codeql-alert:\(.[2]) -->" end)}' \
    | jq -s . > "$work/issues.json"
}
sync() { # sync <説明> : 作った Issue の題と閉じた Issue の番号を出す
  rm -f "$work/created" "$work/closed" "$work/reopened" "$work/body.md" "$work/comment.md"
  bash "$scripts/sync-issues.sh" > "$work/out" 2>&1
  local status=$?
  [ "$status" = 0 ] || { echo "NG  $1（終了コード: ${status}）"; cat "$work/out"; failures=$((failures + 1)); }
}
created() { cut -f1 "$work/created" 2> /dev/null | paste -sd,; }
closed() { cut -f1,2 "$work/closed" 2> /dev/null | tr '\t' ' ' | paste -sd,; }
reopened() { cat "$work/reopened" 2> /dev/null | tr -d '\n' | tr '\t' ' '; }

alerts
issues
sync なし
check "アラートがなければ、Issue を作らない" "" "$(created)"

alerts "3:open:src/main/kotlin/A.kt:high" "4:open:src/main/kotlin/B.kt"
issues "1:OPEN:"
sync 新規
check "開いているアラートごとに、Issue を作る" "CodeQL のアラート #3 を直す: SQL injection,CodeQL のアラート #4 を直す: SQL injection" "$(created)"
check "「Issue_確認待ち」を付け、持ち主を担当者にする" "Issue_確認待ち	owner" "$(sed -n 1p "$work/created" | cut -f2,3)"
check "本文の見出しを、Issue のフォームの項目に合わせる" 4 "$(grep -cxE '### (目的|作るもの・変更するもの|完了の条件|やらないこと)' "$work/body.md")"
check "本文に、場所と規則とアラートへのリンクと目印を書く" 4 \
  "$(grep -cE 'B\.kt. の 12 行目で|java/sql-injection|https://example.com/alert/4|^<!-- codeql-alert:4 -->$' "$work/body.md")"
check "セキュリティの重大度がなければ、もう1つの重大度を書く" 1 "$(grep -c '重大度: error' "$work/body.md")"

alerts "3:open:src/main/kotlin/A.kt:high"
issues "1:OPEN:" "5:OPEN:3"
sync 二重
check "開いた Issue があるアラートでは、Issue を作らない" "" "$(created)"
issues "5:CLOSED:3:NOT_PLANNED:48"
sync 対応しない
check "「対応しない」で閉じた Issue があるアラートでは、作り直さない" "" "$(created)"
check "「対応しない」で閉じた Issue は、開き直さない" "" "$(reopened)"
issues "5:CLOSED:3:COMPLETED:48"
sync 完了の後
check "「完了」で閉じて1日たってもアラートが開いていれば、開き直して「Issue_確認待ち」にする" "5 Issue_確認待ち" "$(reopened)"
check "開き直すときは、作り直さない" "" "$(created)"
issues "5:CLOSED:3:COMPLETED:2"
sync 完了の直後
check "「完了」で閉じてから1日たたないうちは、開き直さない" "" "$(reopened)"
issues "4:CLOSED:3:COMPLETED:72" "5:CLOSED:3:NOT_PLANNED:48"
sync 最後の Issue
check "Issue が複数あれば、最後の Issue の閉じた理由で決める" "" "$(reopened)"
issues "5:CLOSED:3:::OkochiDesu" "6:OPEN:3:::someone"
sync ほかの人
check "GitHub Actions 以外が書いた目印は数えず、Issue を作る" "CodeQL のアラート #3 を直す: SQL injection" "$(created)"

alerts "6:open:.github/workflows/x.yml:medium"
issues
sync github
check ".github/ のアラートでは、手元で直し、ラベルを付けないよう書く" 1 "$(grep -c '「Issue_Workflows実行依頼」ラベルは付けない' "$work/body.md")"

alerts "3:fixed:src/main/kotlin/A.kt:high" "4:dismissed:src/main/kotlin/B.kt" "7:open:src/main/kotlin/C.kt"
issues "5:OPEN:3" "6:OPEN:4" "8:OPEN:7" "9:CLOSED:3"
sync 閉じる
check "アラートが閉じた、開いている Issue だけを、理由に合わせて閉じる" "5 completed,6 not planned" "$(closed)"
check "人間が閉じたときは、閉じた理由をコメントに書く" 1 "$(grep -c 'dismissed: false positive' "$work/comment.md")"

alerts "7:open:src/main/kotlin/C.kt"
issues "10:OPEN:99"
sync 見つからない
check "アラートが見つからない Issue は、閉じない" "" "$(closed)"

if [ "$failures" -gt 0 ]; then
  echo "${failures} 件が期待と違います"
  exit 1
fi
echo "すべて期待どおりです"
