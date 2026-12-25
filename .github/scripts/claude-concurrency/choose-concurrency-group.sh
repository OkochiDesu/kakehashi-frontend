#!/usr/bin/env bash
# Issue か PR の番号から、Claude を動かすジョブの同時実行のグループ（列）の名前を決める。
#
# 目的
#   同時に動かしてよい Claude の数は、認証の方法とプランで変わる。数を YAML に書くと、変えるたびに4つのワークフローを直すことになる。
#   リポジトリの変数 CLAUDE_MAX_PARALLEL で数を変えられるようにする。
#   GitHub Actions の concurrency には「同時に N 件まで」という指定がないので、番号を N で割った余りで N 本の列に分ける。
#
# 全体の流れ
#
#   きっかけ: ai-implement.yml の start ジョブ、ai-fix.yml の select ジョブ、ai-resolve-conflict.yml の prepare ジョブ、daily-improve.yml の select ジョブ
#     1. CLAUDE_MAX_PARALLEL を読む。空なら1とみなす
#     2. 番号を CLAUDE_MAX_PARALLEL で割った余りから、列の名前 claude-<余り> を決める
#   結果: 標準出力に列の名前を書く。番号か CLAUDE_MAX_PARALLEL が1以上の整数でなければ、終了コード1で止まる
#
# 使い方: bash .github/scripts/claude-concurrency/choose-concurrency-group.sh <Issue か PR の番号。どちらもなければ、実行の番号>
# 使う環境変数: CLAUDE_MAX_PARALLEL（リポジトリの変数。未設定なら1）
#
# 前提
#   - 同じ列の Claude は1件ずつ動く。ほかの列が空いていても、番号の余りが同じなら、前の作業が終わるまで待つ
#   - 列の名前は、Claude を動かすジョブの concurrency の group に使う。ほかの用途のグループと名前を重ねない
set -euo pipefail

number=${1:-}
max=${CLAUDE_MAX_PARALLEL:-1}

# 誤った値を1とみなして続けると、設定が効いていないことに気づけないので、止めて知らせる
if ! [[ "$max" =~ ^[1-9][0-9]*$ ]]; then
  echo "リポジトリの変数 CLAUDE_MAX_PARALLEL が「${max}」になっています。1以上の整数にしてください（Settings → Secrets and variables → Actions → Variables）。" >&2
  exit 1
fi
if ! [[ "$number" =~ ^[1-9][0-9]*$ ]]; then
  echo "Issue か PR の番号が「${number}」になっています。呼び出し元のワークフローの番号の渡し方を確かめてください。" >&2
  exit 1
fi

echo "claude-$((number % max))"
