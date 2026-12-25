#!/usr/bin/env bash
# human-tasks/ のスクリプトを試す。
#
# 目的
#   検査に誤りがあると、人間の作業が残ったままマージできたり、作業のない PR を止めたりする。
#   PR の本文を変えて、止める場面と止めない場面を数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 場面ごとに PR の本文を変えて check-human-tasks.sh を動かし、期待する結果と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/human-tasks/tests/test-human-tasks.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u

tasks=$(cd "$(dirname "$0")/.." && pwd)/check-human-tasks.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

body() { # body <期待する終了コード> <説明> <PR の本文> [出るべき文]
  PR_BODY="$3" bash "$tasks" > "$work/out" 2>&1
  local status=$?
  if [ "$status" = "$1" ] && grep -qF -- "${4:-}" "$work/out"; then
    echo "OK  $2"
  else
    echo "NG  $2（終了コード: ${status}）"
    cat "$work/out"
    failures=$((failures + 1))
  fi
}
h='## マージ前に人間がすること'
body 0 "章がなければ通す" $'## 目的\n\n- [ ] これは作業ではない'
body 0 "本文が空でも通す" ''
body 1 "チェックのない作業があれば止める" "$h"$'\n\n- [ ] 一覧に登録する\n- [x] 終わった' '- [ ] 一覧に登録する'
body 0 "すべてにチェックがあれば通す" "$h"$'\n\n- [x] 一覧に登録する\n- [X] 鍵を置く'
body 0 "次の見出しの後のチェックボックスは数えない" "$h"$'\n\n- [x] 終わった\n\n## 注意点\n\n- [ ] 作業ではない'
body 1 "改行が CRLF でも見つける" "$h"$'\r\n\r\n- [ ] 一覧に登録する\r\n' '一覧に登録する'
body 1 "字下げした項目や * の項目も見つける" "$h"$'\n\n  * [ ] 鍵を置く' '鍵を置く'
body 0 "見出しの深さが違えば、別の章として扱う" $'### マージ前に人間がすること\n\n- [ ] 例'

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
