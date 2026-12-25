#!/usr/bin/env bash
# ファイルの一覧から、設定のファイルか、GitHub Actions の Claude に変えさせないファイルだけを選ぶ。
#
# 目的
#   設定のほとんどは Claude に任せるが、Claude への制限を決めるファイルまで変えられると、制限が意味を失う。
#   どのファイルを任せないかを1か所で決め、自動実装、自動修正、競合の解消の判断が食い違わないようにする。
#
# 全体の流れ
#
#   きっかけ: Claude に PR を任せるかを決めるとき（select-findings.sh、scan-conflicts.sh）、Claude の変更を push する前（create-pr.sh、apply-fix.sh、
#             apply-merge.sh）、CodeQL のアラートから Issue を作るとき（sync-issues.sh）、確認用の Issue の「進め方」を決めるとき（create-followup-issues.sh）
#     1. 標準入力から、ファイルのパスを1行に1つずつ読む
#     2. 指定した種類に当てはまるものを選ぶ
#          - config: 設定のファイル（human-only を含む。.github/docs/ の文書と .github/status.md は除く）
#          - human-only: Claude に変えさせず、人間が手元の Claude Code と変えるファイル
#   結果: 当てはまるパスを標準出力に書く。1つもなければ何も書かず、どちらも終了コード 0
#
# 使い方: git diff --name-only | bash .github/scripts/config-files/filter-config-files.sh <config|human-only>
#
# 前提
#   - 任せない理由は docs/adr/infra-0020-ai-config-changes.md
#   - human-only を変えたら、Claude を動かす3つのワークフローの --disallowedTools も合わせる
set -euo pipefail

human_only=(
  # push しただけで、マージする前に動かせる。Action は、Claude のトークンがあるジョブの中で動く
  '\.github/(workflows|actions)/.*'
  # 誰の頼みで Claude を動かすか、Claude の変更を push してよいか、マージしてよいかを決める
  '\.github/scripts/config-files/.*'
  '\.github/scripts/ai-implement/(confirm-start|create-pr)\.sh'
  '\.github/scripts/ai-fix/(select-findings|collect-ci-failure|apply-fix)\.sh'
  '\.github/scripts/pr-comments/.*'
  '\.github/scripts/ai-resolve-conflict/apply-merge\.sh'
  '\.github/scripts/ai-review/select-pr\.sh'
  '\.github/scripts/pr-conflict-scan/scan-conflicts\.sh'
  '\.github/scripts/human-tasks/check-human-tasks\.sh'
  '\.github/scripts/pr-impact/.*'
  '\.github/scripts/daily-improve/.*'
  # Claude が書いたものを、保存するか公開する前の検査
  '\.github/scripts/claude-output/.*'
  '(\.github/|docs/)?CODEOWNERS'
  # Claude Code に許す操作、操作を止める hook、起動する外部のプログラム、GitHub App の鍵の使い方
  '(.*/)?\.claude/settings[^/]*\.json'
  '(.*/)?\.claude/hooks(/.*)?'
  '(.*/)?\.mcp\.json'
  '\.claude/scripts/gh-ai\.sh'
)
config=(
  "${human_only[@]}"
  '(\.github|\.claude|\.githooks|\.devcontainer)/.*'
  '(.*/)?CLAUDE\.md'
  'mise\.toml'
)
# .github/ にあるが、動きを変えない文書。CLAUDE.md は Claude が指示として読むので、ここに当てはめない
document='\.github/(docs/(README|[a-z0-9-]+)|status)\.md'

case "${1:-}" in
  config) patterns=("${config[@]}") ;;
  human-only) patterns=("${human_only[@]}") ;;
  *) echo "使い方: filter-config-files.sh <config|human-only>" >&2; exit 2 ;;
esac

# Git は、特別な文字を含むパスを " で囲んで出す。囲まれていても見落とさない
joined=$(IFS='|'; echo "${patterns[*]}")
status=0
# 文字として正しくないバイトを含む名前も見落とさないように、バイトのまま比べる
matched=$(LC_ALL=C grep -aE "^\"?(${joined})\"?\$") || status=$?
# 1は「当てはまるものがない」。2以上は調べられなかったので、呼び出した側を止める
[ "$status" -le 1 ] || exit "$status"
if [ "$1" = config ] && [ -n "$matched" ]; then
  matched=$(LC_ALL=C grep -avE "^\"?${document}\"?\$" <<< "$matched") || status=$?
  [ "$status" -le 1 ] || exit "$status"
fi
[ -z "$matched" ] || printf '%s\n' "$matched"
