#!/usr/bin/env bash
# 数えた数字を、Langfuse に送る。
#
# 目的
#   ファイルの数字を並べるだけでは、良くなっているか、どこで時間を使ったかが分かりにくい。
#   Langfuse の画面で、PR ごとの流れと、数字の移り変わりを見られるようにする。
#
# 全体の流れ
#
#   きっかけ: record-metrics.yml の send ジョブ。collect ジョブの成果物を受け取った後
#     1. 1つの PR を、1つのトレース（ひと続きの記録）にして送る。Claude が動いた分と、使った道具は、その中に並べる … build-trace.jq
#        暗号化された文章（プロンプト、返答、コマンド）があれば、鍵で開いて一緒に送る
#     2. 数えられた項目を、そのトレースの点数（score）として送る … build-scores.jq
#   結果: 1件でも受け付けられなければ、終了コード 1 にする。同じ PR は同じ番号で送るので、やり直しても点数は増えない
#
# 使い方: bash .github/scripts/record-metrics/send-metrics.sh <数えたファイルのフォルダ>
# 使う環境変数: LANGFUSE_BASE_URL、LANGFUSE_PROJECT_ID、LANGFUSE_SECRET_KEY、TRANSCRIPT_PRIVATE_KEY（文章を開く鍵。なければ文章を送らない）、GH_REPO
#
# 前提
#   - 開いた文章は、ログに出さない。リポジトリが公開で、ログは誰でも見られるため
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
if [ -z "$LANGFUSE_PROJECT_ID" ] || [ -z "$LANGFUSE_SECRET_KEY" ]; then
  echo "::error::Langfuse の鍵かプロジェクトの ID がありません。Environment「langfuse」に登録してください（docs/notes/github-actions.md）"
  exit 1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# 鍵をコマンドの引数に書くと、ほかのプロセスから見えるので、ファイルで渡す
(umask 077; printf 'Authorization: Bearer %s\nlangfuse-project-id: %s\nx-langfuse-ingestion-version: 4\nContent-Type: application/json\n' \
  "$LANGFUSE_SECRET_KEY" "$LANGFUSE_PROJECT_ID" > "$work/headers")

send() { # send <パス> <送るファイル> : 応答を response に書き、HTTP の番号を出す
  curl -sS --max-time 30 -o "$work/response" -w '%{http_code}' -H "@$work/headers" --data-binary "@$2" "$LANGFUSE_BASE_URL$1"
}

(umask 077; printf '%s\n' "${TRANSCRIPT_PRIVATE_KEY:-}" > "$work/private-key.pem")

# 暗号化された文章を開き、.usage[].transcript を中身に置き換える。開けなければ、文章だけを外す
open_transcripts() { # open_transcripts <数えたファイル>
  local index opened=0
  cp "$1" "$work/pr.json"
  for index in $(jq '.usage | to_entries[] | select(.value.transcript) | .key' "$1"); do
    if [ -n "${TRANSCRIPT_PRIVATE_KEY:-}" ] \
      && jq -r --argjson i "$index" '.usage[$i].transcript' "$1" | base64 -d > "$work/transcript.cms" 2> /dev/null \
      && openssl cms -decrypt -binary -inform DER -in "$work/transcript.cms" -inkey "$work/private-key.pem" -out "$work/transcript.json" 2> /dev/null \
      && jq --argjson i "$index" --slurpfile transcript "$work/transcript.json" '.usage[$i].transcript = $transcript[0]' "$work/pr.json" > "$work/next.json" 2> /dev/null; then
      opened=$((opened + 1))
    else
      echo "::warning::#$(jq .pr "$1") の文章を開けなかったため、数字だけを送ります。鍵の登録を確かめてください（docs/notes/github-actions.md）"
      jq --argjson i "$index" 'del(.usage[$i].transcript)' "$work/pr.json" > "$work/next.json"
    fi
    mv "$work/next.json" "$work/pr.json"
  done
  if [ "$opened" -gt 0 ]; then echo "文章を開きました: ${opened}件"; fi
}

build_trace() { jq -c -f "$here/build-trace.jq" --arg trace "$trace" --arg repo "$GH_REPO" "$1" > "$work/trace.json"; }

failed=0
for file in "$1"/*.json; do
  pr=$(jq .pr "$file")
  # トレースの番号は16バイト。リポジトリと PR の番号から決め、送り直しても同じにする
  trace=$(printf '%s#%s' "$GH_REPO" "$pr" | sha256sum | cut -c1-32)
  open_transcripts "$file"
  build_trace "$work/pr.json"
  # 大きすぎると受け付けられないおそれがあるので、文章を外して送る
  if [ "$(stat -c %s "$work/trace.json")" -gt 4000000 ]; then
    echo "::warning::#$pr は大きすぎるため、文章を外して送ります"
    jq 'del(.usage[].transcript)' "$file" > "$work/pr.json"
    build_trace "$work/pr.json"
  fi
  # それでも大きければ、道具の一覧も外す。数字と点数は必ず届くようにする
  if [ "$(stat -c %s "$work/trace.json")" -gt 4000000 ]; then
    echo "::warning::#$pr はまだ大きすぎるため、道具の一覧も外して送ります"
    jq 'del(.usage[].transcript, .usage[].tools)' "$file" > "$work/pr.json"
    build_trace "$work/pr.json"
  fi
  jq -f "$here/build-scores.jq" --arg trace "$trace" "$file" > "$work/scores.json"
  code=$(send /api/public/otel/v1/traces "$work/trace.json") || code=000
  # 一部だけ受け付けたときも 200 が返る
  if [[ "$code" != 2* ]] || ! jq -e '(.partialSuccess.rejectedSpans // 0 | tonumber) == 0' "$work/response" > /dev/null; then
    echo "::error::#$pr のトレースを送れませんでした（HTTP $code）"
    failed=1
    continue
  fi
  code=$(send /api/public/scores "$work/scores.json") || code=000
  # 207 は、一部の点数だけを受け付けたとき
  if [ "$code" != 200 ] && [ "$code" != 202 ]; then
    echo "::error::#$pr の点数を送れませんでした（HTTP $code）"
    failed=1
    continue
  fi
  echo "#$pr を送りました"
done
exit "$failed"
