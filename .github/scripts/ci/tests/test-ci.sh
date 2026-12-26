#!/usr/bin/env bash
# check-docs.sh が、問題を見つけ、問題のない文書を止めないことを試す。
#
# 目的
#   検査に誤りがあると、問題を見逃したり、正しい文書の PR を止めたりする。
#   検査そのものが正しく動くことを確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 一時フォルダに、問題のない文書を作る
#     2. 場面ごとに中身を変えて check-docs.sh を動かし、期待する結果と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ci/tests/test-ci.sh
set -u

script=$(cd "$(dirname "$0")/.." && pwd)/check-docs.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# 問題のない文書を用意する。続けて中身を変え、expect を呼ぶ
setup() {
  rm -rf "$work/repo"
  mkdir -p "$work/repo/docs/rules"
  cd "$work/repo" || exit 1
  git init -q
  echo '[目次](docs/rules/README.md)' > README.md
  echo '[a](a.md)' > docs/rules/README.md
  echo '# a' > docs/rules/a.md
}
expect() { # expect <期待する終了コード> <説明> [出るべき文]
  git add -A
  bash "$script" > "$work/out" 2>&1
  local status=$?
  if [ "$status" = "$1" ] && grep -qF -- "${3:-}" "$work/out"; then
    echo "OK  $2"
  else
    echo "NG  $2（終了コード: ${status}）"
    cat "$work/out"
    failures=$((failures + 1))
  fi
}

setup; expect 0 "問題のない文書は通す"
setup; echo '[x](docs/none.md)' >> README.md; expect 1 "リンク切れを見つける" "リンク先がありません: docs/none.md"
setup; echo '[x](README.md) と [y](none.md)' >> README.md; expect 1 "1行に2つあっても見つける" "none.md"
setup; echo '[x](none.md#a)' >> README.md; expect 1 "見出し付きのリンク切れも見つける" "none.md"
setup; echo '[x](../README.md)' >> docs/rules/a.md; expect 1 "ファイルの場所から見てリンク先を探す" "../README.md"
setup; echo '[x](https://example.com/a) [y](#a) [z](../../issues?q=1) [v](../../pulls?q=1) [w](mailto:a@example.com)' >> README.md; expect 0 "外部、見出し、GitHub の画面へのリンクは調べない"
setup; printf '```\n[x](none.md)\n```\n`[y](none.md)`\n' >> README.md; expect 0 "コードの中の例は調べない"
setup; echo '# b' > docs/rules/b.md; expect 1 "目次への載せ忘れを見つける" "目次に載っていない文書があります: b.md"
setup; mkdir -p .github/docs; echo '[a](a.md)' > .github/docs/README.md; echo '# a' > .github/docs/a.md; echo '# b' > .github/docs/b.md; expect 1 ".github/docs/ でも、目次への載せ忘れを見つける" "目次に載っていない文書があります: b.md"
setup; echo '# b' > docs/rules/b.md; echo '[x](none.md)' >> README.md; expect 1 "複数の問題をすべて数える" "2件の問題があります"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
