#!/usr/bin/env bash
# Claude が返した答えに、トークンが含まれていないか調べてから、ファイルに書く。
#
# 目的
#   答えは PR や Issue に公開する。書き込むジョブに渡す前に止めないと、トークンが漏れるおそれがある。
#
# 使い方: bash .github/scripts/claude-output/save-result.sh <書くファイル>
# 使う環境変数: RESULT（Claude の答え）、CLAUDE_TOKEN、JOB_TOKEN
#
# 前提
#   - ファイルを書き換える道具を Claude に渡していないジョブで使う
#   - 答えが空か、問題があれば、ファイルを残さずに終了コード 1 にする
set -euo pipefail

if [ -z "${RESULT:-}" ]; then
  echo "::error::Claude の答えが空のため、中止しました"
  exit 1
fi
printf '%s\n' "$RESULT" > "$1"
if ! reason=$(bash "$(dirname "$0")/find-secrets.sh" "$1"); then
  rm -f "$1"
  echo "::error::Claude の答えに、${reason:-問題がある}ため、中止しました。トークンが含まれていたときは、そのトークンを無効にして作り直してください"
  exit 1
fi
