#!/usr/bin/env bash
# Claude の使用量、使った道具、暗号化したやり取りの文章を、評価の記録のためにファイルに書く。
#
# 目的
#   AI の作業が良くなったか悪くなったかを比べるには、実行ごとの記録が要る。記録は後から作れない。
#   成果物は誰でも取れるので、そのまま残すのは数字と決まった語だけにし、文章は暗号化する。
#
# 全体の流れ
#
#   きっかけ: Claude を動かす4つのワークフロー（ai-implement、ai-review、ai-fix、ai-resolve-conflict）。Claude が動いた後
#     1. 数字と、使った道具の名前を書く                                         … usage.jq
#     2. 証明書がなければ終わる
#     3. プロンプト、返答、コマンドの全文を取り出す                             … transcript.jq
#     4. トークンや秘密鍵のような文字列があれば、文章を残さずに終わる           … find-secrets.sh
#     5. 文章を暗号化して、1 のファイルに足す。開ける鍵は record-metrics.yml の send ジョブだけが使える
#   結果: $RUNNER_TEMP/usage.json。1 に失敗したら終了コード 1。文章だけを残せなかったときは、警告を表示して成功にする
#
# 使い方: bash <フォルダ>/write-usage.sh <ワークフローの名前>
# 使う環境変数: EXECUTION_FILE（Claude の実行の記録）、CERTIFICATE（暗号化する証明書。空なら文章を残さない）、CLAUDE_TOKEN、JOB_TOKEN と、
#               GitHub Actions が用意する RUNNER_TEMP、GITHUB_RUN_ID、GITHUB_SHA
set -euo pipefail

here=$(dirname "$0")
usage="$RUNNER_TEMP/usage.json"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

jq --arg workflow "$1" -f "$here/usage.jq" "$EXECUTION_FILE" > "$work/usage.json"
mv "$work/usage.json" "$usage"
[ -n "${CERTIFICATE:-}" ] || exit 0

add_transcript() {
  local prompt="$RUNNER_TEMP/claude-prompts/claude-prompt.txt" reason
  [ -f "$prompt" ] || prompt=/dev/null
  jq --rawfile prompt "$prompt" -f "$here/transcript.jq" "$EXECUTION_FILE" > "$work/transcript.json" || return 1
  if ! reason=$(bash "$here/find-secrets.sh" "$work/transcript.json"); then
    echo "::warning::やり取りの文章に、${reason:-問題がある}ため、文章は残しません"
    return 0
  fi
  printf '%s\n' "$CERTIFICATE" > "$work/certificate.pem"
  openssl cms -encrypt -binary -aes-256-gcm -outform DER -in "$work/transcript.json" -out "$work/transcript.cms" "$work/certificate.pem" || return 1
  base64 -w0 "$work/transcript.cms" > "$work/transcript.txt" || return 1
  jq --rawfile transcript "$work/transcript.txt" '. + {transcript: $transcript}' "$usage" > "$work/usage.json" || return 1
  mv "$work/usage.json" "$usage"
}
add_transcript || echo "::warning::やり取りの文章を取り出すか、暗号化するのに失敗したため、文章は残しません"
