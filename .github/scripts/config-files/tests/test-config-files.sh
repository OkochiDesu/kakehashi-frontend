#!/usr/bin/env bash
# config-files/ のスクリプトと、それを使うワークフローの指定を試す。
#
# 目的
#   一覧から1つ抜けるだけで、Claude が自分への制限を変えられるようになる。
#   一覧の間違い、ファイルの名前を変えたときの直し忘れ、ワークフローとの食い違いを、CI で見つける。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. ファイルごとに、設定か、Claude に変えさせないものかを試す
#     2. 名前で指定したスクリプトが、すべて実際にあるかを試す
#     3. Claude を動かす3つのワークフローが、同じファイルの書き換えを禁止しているかを試す
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/config-files/tests/test-config-files.sh
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
root=$(cd "$scripts/../../.." && pwd)
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}
filter() { bash "$scripts/filter-config-files.sh" "$1"; }
kind() { # kind <パス> : どの種類に当てはまるか
  if [ -n "$(filter human-only <<< "$1")" ]; then printf 'human-only '; fi
  if [ -n "$(filter config <<< "$1")" ]; then printf 'config'; else printf 'なし'; fi
}

echo "--- 種類を分ける"
for path in .github/workflows/ci.yml .github/actions/setup-toolchain/action.yml .github/scripts/config-files/filter-config-files.sh \
  .github/scripts/config-files/tests/test-config-files.sh .github/scripts/ai-implement/create-pr.sh .github/scripts/ai-implement/confirm-start.sh \
  .github/scripts/ai-fix/select-findings.sh .github/scripts/ai-fix/collect-ci-failure.sh .github/scripts/pr-comments/pr-comments.jq .github/scripts/ai-fix/apply-fix.sh .github/scripts/ai-resolve-conflict/apply-merge.sh \
  .github/scripts/ai-review/select-pr.sh .github/scripts/pr-conflict-scan/scan-conflicts.sh .github/scripts/human-tasks/check-human-tasks.sh .github/scripts/pr-impact/list-files-to-review.sh .github/scripts/claude-output/usage.jq \
  .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS .claude/settings.json .claude/settings.local.json src/.claude/settings.json \
  .claude/hooks .claude/hooks/require-gh-ai.sh .claude/scripts/gh-ai.sh .mcp.json src/.mcp.json '".github/workflows/\343\201\202.yml"' '".claude/settings\t.json"'; do
  check "Claude に変えさせない: $path" "human-only config" "$(kind "$path")"
done
for path in .github/scripts/ci/check-docs.sh .github/scripts/ai-implement/read-issue.sh .github/labels.yml .github/dependabot.yml .github/README.md \
  .claude/skills/adr/SKILL.md .claude/agents/goldfish-review.md .claude/rules/workflow.md .githooks/pre-push .devcontainer/Dockerfile \
  .github/docs/CLAUDE.md .github/docs/a.sh .github/docs/.claude/rules/x.md  CLAUDE.md src/CLAUDE.md mise.toml; do
  check "設定だが、Claude に任せる: $path" "config" "$(kind "$path")"
done
for path in app/A.vue .github/docs/ai-fix.md .github/docs/README.md .github/status.md docs/notes/github-actions.md package.json README.md docs/CLAUDE.md.txt x/mise.toml; do
  check "設定ではない: $path" "なし" "$(kind "$path")"
done
check "文字として正しくない名前でも、見落とさない" 1 "$(printf '.claude/hooks/\377.sh\n' | filter human-only | wc -l | tr -d ' ')"
check "当てはまるものだけを出す" ".github/workflows/a.yml,.mcp.json" "$(printf '%s\n' a.txt .github/workflows/a.yml CLAUDE.md .mcp.json | filter human-only | paste -sd,)"
check "文書と設定が混ざれば、設定だけを出す" ".github/labels.yml" "$(printf '%s\n' .github/docs/ci.md .github/labels.yml .github/status.md | filter config | paste -sd,)"
filter human-only < /dev/null; check "空の一覧でも成功する" 0 "$?"
filter x < /dev/null 2> /dev/null; check "種類の名前が違えば失敗する" 2 "$?"

echo "--- 実際のファイルとの食い違い"
# 名前を変えると、一覧の古い名前には何も当てはまらなくなり、守られなくなる
named=$(sed -nE "s#^  '\\\\\.github/scripts/([a-z-]+)/\\(?([a-z|-]+)\\)?\\\\\.sh'\$#\1 \2#p" "$scripts/filter-config-files.sh" \
  | while read -r dir names; do tr '|' '\n' <<< "$names" | sed "s#.*#$dir/&.sh#"; done)
missing=""
while IFS= read -r script; do
  [ -f "$root/.github/scripts/$script" ] || missing="$missing $script"
done <<< "$named"
check "名前で指定したスクリプトが、すべてある" "" "$missing"
check "名前で指定したスクリプトを、すべて取り出せている" 9 "$(wc -l <<< "$named" | tr -d ' ')"

for workflow in ai-implement ai-fix ai-resolve-conflict; do
  denied=$(grep -E '^ +--disallowedTools ' "$root/.github/workflows/$workflow.yml")
  missing=""
  for target in './.github/workflows/**' './.github/actions/**' './.claude/settings*.json' './.claude/hooks/**'; do
    for tool in Edit Write; do grep -qF "$tool($target)" <<< "$denied" || missing="$missing $tool($target)"; done
  done
  check "$workflow.yml が、Claude に変えさせないファイルの書き換えを禁止する" "" "$missing"
done

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
