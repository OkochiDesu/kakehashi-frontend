#!/usr/bin/env bash
# 書き込むジョブに渡すファイルに、トークンやシンボリックリンクが含まれていれば止める。
#
# 目的
#   成果物は誰でも取れるので、保存した時点で公開される。
#   保存する前に調べて止めないと、後の検査で見つけても、もう見られているおそれがある。
#
# 全体の流れ
#
#   きっかけ: ai-implement.yml、ai-fix.yml、ai-resolve-conflict.yml。Claude の変更を $RUNNER_TEMP/handoff/ にまとめた後
#     1. 通常のファイルではないもの（シンボリックリンクなど）があれば止める
#     2. 渡すファイル、その名前、変更したファイルそのものに、トークンや秘密鍵がないか調べる … find-secrets.sh
#   結果: 問題があれば、理由を表示して終了コード 1
#
# 使い方: bash <main から取り直したフォルダ>/check-handoff.sh
# 使う環境変数: RUNNER_TEMP、CLAUDE_TOKEN、JOB_TOKEN
#
# 前提
#   - 変更を git add した後に、リポジトリの一番上で実行する
set -euo pipefail

out="$RUNNER_TEMP/handoff"

# 下の検査はリンク先を調べないが、保存するときはリンク先の中身が読まれる
if [ -n "$(find "$out" ! -type f ! -type d)" ]; then
  echo "::error::成果物に、通常のファイルではないもの（シンボリックリンクなど）が含まれているため、中止しました"
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# patch の中のバイナリは圧縮されていて検索できないので、変更したファイルそのものも調べる
git checkout-index -a --prefix="$work/files/"
mkdir -p "$work/files"
# ファイル名は、成果物をダウンロードした人に見える
find "$out" > "$work/names.txt"

if ! reason=$(bash "$(dirname "$0")/find-secrets.sh" "$out" "$work/files" "$work/names.txt"); then
  echo "::error::成果物に、${reason:-問題がある}ため、中止しました。トークンが含まれていたときは、そのトークンを無効にして作り直してください"
  exit 1
fi
