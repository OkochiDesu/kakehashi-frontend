#!/usr/bin/env bash
# claude-concurrency/ のスクリプトと、それを使うワークフローとの食い違いを試す。
#
# 使い方: bash .github/scripts/claude-concurrency/tests/test-claude-concurrency.sh
set -uo pipefail

root=$(cd "$(dirname "$0")/../../../.." && pwd)
lane="$root/.github/scripts/claude-concurrency/choose-concurrency-group.sh"
failed=0

check() { # check <説明> <期待する値> <実際の値>
  if [ "$2" = "$3" ]; then
    echo "OK: $1"
  else
    echo "NG: $1（期待: $2、実際: $3）"
    failed=1
  fi
}

run() { # run <CLAUDE_MAX_PARALLEL の値> <番号>。出力と終了コードを「出力/終了コード」の形で返す
  local out code
  out=$(CLAUDE_MAX_PARALLEL="$1" bash "$lane" "$2" 2> /dev/null)
  code=$?
  echo "$out/$code"
}

check "変数が未設定なら、すべて同じ列にする" "claude-0/0" "$(env -u CLAUDE_MAX_PARALLEL bash "$lane" 53)/$?"
check "変数が空なら、すべて同じ列にする" "claude-0/0" "$(run "" 53)"
check "1なら、すべて同じ列にする" "claude-0/0" "$(run 1 53)"
check "3なら、番号を3で割った余りの列にする" "claude-2/0" "$(run 3 53)"
check "番号が割り切れるときは、列0にする" "claude-0/0" "$(run 3 51)"
check "0は誤りとして止める" "/1" "$(run 0 53)"
check "数でない値は誤りとして止める" "/1" "$(run abc 53)"
check "番号が空なら止める" "/1" "$(run 1 "")"
message=$(CLAUDE_MAX_PARALLEL=x bash "$lane" 1 2>&1 > /dev/null)
check "誤りのときは、直し方を書く" あり "$(grep -q "1以上の整数にしてください" <<< "$message" && echo あり || echo なし)"

# Claude を動かすジョブがすべて列を使い、変数を渡していること。どれかが古いグループのままだと、上限を超えて動く
for f in ai-implement ai-fix ai-resolve-conflict daily-improve; do
  yml="$root/.github/workflows/$f.yml"
  check "$f.yml が CLAUDE_MAX_PARALLEL を渡す" 1 "$(grep -c 'CLAUDE_MAX_PARALLEL: ${{ vars.CLAUDE_MAX_PARALLEL }}' "$yml")"
  check "$f.yml に、古いグループ ai-implement が残っていない" 0 "$(grep -c 'group: ai-implement$' "$yml")"
done

exit "$failed"
