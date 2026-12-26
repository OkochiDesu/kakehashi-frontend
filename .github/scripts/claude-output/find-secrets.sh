#!/usr/bin/env bash
# ファイルの中に、トークンや秘密鍵が含まれていないか調べる。
#
# 目的
#   Claude が書いたものは、成果物、PR、Issue で公開され、ログと違って自動では伏せ字にならない。
#   探す形を1か所に書き、調べる場所によって、見つけられるものが違ってしまうのを防ぐ。
#
# 全体の流れ
#
#   きっかけ: Claude が書いたものを、保存するか公開する前。Claude のジョブと、書き込むジョブの両方で調べる
#     1. ジョブが持っているトークンそのものと、base64 に変えたものを探す（--shapes-only では省く）
#     2. トークンや秘密鍵の形をした文字列を探す
#   結果: 見つからなければ終了コード 0。見つかったか、調べられなければ、「〜に、」に続く理由を標準出力に書き、終了コード 1。見つけた値は書かない
#
# 使い方: bash .github/scripts/claude-output/find-secrets.sh [--shapes-only] <ファイルかフォルダ...>（- は標準入力）
# 使う環境変数: CLAUDE_TOKEN、JOB_TOKEN（--shapes-only のときは要らない）
#
# 前提
#   - --shapes-only は、Claude のトークンを持たない、書き込むジョブだけで使う
set -euo pipefail

unreadable="トークンや秘密鍵が含まれていないかを、調べられない"
search() { # search <見つかったときの理由> <grep の引数...> : 見つからなかったとき（終了コードが 1）だけ先へ進む
  local reason="$1" status=0
  shift
  grep -rqa "$@" 2> /dev/null || status=$?
  if [ "$status" -eq 0 ]; then echo "$reason"; exit 1; fi
  if [ "$status" -ne 1 ]; then echo "$unreadable"; exit 1; fi
}

if [ "${1:-}" = --shapes-only ]; then
  shift
  tokens=false
else
  tokens=true
fi
# 場所を渡し忘れると、grep は今のフォルダを調べ、何もなかったことになる
if [ "$#" -eq 0 ]; then echo "$unreadable"; exit 1; fi

if [ "$tokens" = true ]; then
  # 空のまま探すと、すべてに当てはまるか、何も見つからない
  if [ -z "${CLAUDE_TOKEN:-}" ] || [ -z "${JOB_TOKEN:-}" ]; then echo "$unreadable"; exit 1; fi
  patterns=$(mktemp)
  trap 'rm -f "$patterns"' EXIT
  for token in "$CLAUDE_TOKEN" "$JOB_TOKEN"; do
    printf '%s\n' "$token"
    printf '%s' "$token" | base64 -w0
    echo
  done > "$patterns"
  search "トークンが含まれている" -F -f "$patterns" -- "$@"
fi
search "トークンや秘密鍵のような文字列が含まれている" \
  -E -e 'sk-ant-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9_]{20}|github_pat_[A-Za-z0-9_]{20}|-----BEGIN [A-Z ]*PRIVATE KEY-----' -- "$@"
