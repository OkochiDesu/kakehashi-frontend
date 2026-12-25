#!/usr/bin/env bash
# report-failures/ のスクリプトを試す。
#
# 目的
#   失敗を見落とすと、人間が気づかないまま自動の処理が止まり続ける。
#   失敗でないものや、人間がすでに直した失敗を数えたり、同じ失敗で Issue を作り続けたりすると、Issue が増えて読まれなくなる。
#   何も書き込まずに、Issue を作る場面と作らない場面を数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換え、実行の一覧と、開いている Issue を用意する
#     2. 場面ごとにスクリプトを動かし、作った Issue を期待と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/report-failures/tests/test-report-failures.sh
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

# 偽の gh。実行の一覧と開いている Issue を返し、作った Issue は $WORK/created に1行ずつ「題<タブ>担当者」で残す
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "run list"*) cat "$WORK/runs.json" ;;
  "issue list"*) cat "$WORK/open.txt" ;;
  "issue create"*)
    while [ $# -gt 0 ]; do
      case "$1" in
        --title) title="$2"; shift ;;
        --body) printf '%s' "$2" > "$WORK/body.md"; shift ;;
        --assignee) assignee="$2"; shift ;;
      esac
      shift
    done
    printf '%s\t%s\n' "$title" "$assignee" >> "$WORK/created"
    echo "https://github.com/o/r/issues/1"
    ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

runs() { # runs <ワークフロー:結果:作られたのは何時間前[:終わったのは何時間前]...>。終わった時刻を省くと、作られた時刻と同じ
  printf '%s\n' "$@" | jq -R --arg now "$(date -u +%s)" 'select(. != "") | split(":")
    | {databaseId: 1, workflowName: .[0], conclusion: .[1], event: "workflow_run", url: "https://example.com/run",
       createdAt: (($now | tonumber) - (.[2] | tonumber) * 3600 | todate),
       updatedAt: (($now | tonumber) - ((.[3] // .[2]) | tonumber) * 3600 | todate)}' | jq -s . > "$work/runs.json"
}
report() { # report <説明> [開いている Issue の題...] : 作った Issue の題を「,」でつないで出す
  rm -f "$work/created" "$work/body.md"
  printf '%s\n' "${@:2}" > "$work/open.txt"
  bash "$scripts/report-failures.sh" > "$work/out" 2>&1
  local status=$?
  [ "$status" = 0 ] || { echo "NG  $1（終了コード: ${status}）"; cat "$work/out"; failures=$((failures + 1)); }
  cut -f1 "$work/created" 2> /dev/null | paste -sd,
}

runs "AI fix:success:1" "CI:skipped:2" "AI review:cancelled:3"
check "失敗がなければ、Issue を作らない" "" "$(report なし)"
runs "AI fix:startup_failure:1" "AI review:success:1"
check "ジョブが動く前に止まった失敗（startup_failure）で、Issue を作る" "Actions の失敗: AI fix" "$(report startup)"
check "持ち主を担当者にする" owner "$(cut -f2 "$work/created")"
check "本文に、AI に実装させる Issue ではないと書く" 1 "$(grep -c 'AI に実装させる Issue ではありません' "$work/body.md")"
check "本文に、結果と実行ログへのリンクを書く" 2 "$(grep -cE 'startup_failure … \[実行ログ\]\(https://example.com/run\)|## すること' "$work/body.md")"
runs "AI fix:failure:1" "AI fix:timed_out:2" "AI review:failure:3"
check "ワークフローごとに、Issue を1つ作る" "Actions の失敗: AI fix,Actions の失敗: AI review" "$(report 複数)"
runs "AI fix:failure:1" "AI fix:timed_out:2"
check "同じワークフローの失敗は、1つの Issue にまとめる" "Actions の失敗: AI fix" "$(report まとめる)"
check "まとめた Issue に、失敗した実行をすべて書く" 2 "$(grep -c '^- ' "$work/body.md")"
runs "AI fix:startup_failure:3" "AI fix:success:1"
check "失敗の後に成功していれば、直ったとみなして作らない" "" "$(report 直った)"
runs "AI fix:startup_failure:3" "AI fix:skipped:1"
check "失敗の後が skipped だけなら、直ったとはみなさない" "Actions の失敗: AI fix" "$(report skipped)"
runs "AI fix:success:5" "AI fix:failure:1"
check "成功の後に失敗したら作る" "Actions の失敗: AI fix" "$(report 成功の後)"
runs "AI fix:failure:4" "AI fix:success:3" "AI fix:failure:1"
check "成功の後にまた失敗したら、最後の失敗で判断して作る" "Actions の失敗: AI fix" "$(report また失敗)"
runs "AI fix:failure:2" "AI review:success:1"
check "別のワークフローの成功では、直ったとみなさない" "Actions の失敗: AI fix" "$(report 別)"
runs "AI fix:failure:30"
check "26時間より前に終わった失敗は数えない" "" "$(report 古い)"
check "HOURS で、調べる時間を変えられる" "Actions の失敗: AI fix" "$(HOURS=48 report 長い)"
runs "AI fix:failure:25"
check "毎日の実行が遅れても漏れないよう、25時間前に終わった失敗も数える" "Actions の失敗: AI fix" "$(report 遅れ)"
runs "AI fix:failure:27:1"
check "作られたのは範囲の前でも、範囲の中で終わった失敗は数える" "Actions の失敗: AI fix" "$(report 長く動いた)"
runs "AI fix:failure:1" "AI review:failure:1"
check "同じ題の Issue が開いていれば、作らない" "Actions の失敗: AI review" "$(report 開いている "Actions の失敗: AI fix" "別の Issue")"
check "題が一部だけ同じ Issue では、作るのをやめない" "Actions の失敗: AI fix,Actions の失敗: AI review" "$(report 一部 "Actions の失敗: AI fix の件")"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
