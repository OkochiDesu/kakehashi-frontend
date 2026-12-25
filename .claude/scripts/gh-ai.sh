#!/usr/bin/env bash
# gh と git を、GitHub App「kakehashi-ai」の権限で実行する。投稿と push は kakehashi-ai[bot] の名前になる。
#
# 目的
#   手元の Claude の投稿と push が人間の名前になると、人間の操作と見分けられず、自分の PR を自分で承認できない問題も起きる。
#   bot の名前で行い、人間が承認できるようにする。
#
# 全体の流れ
#
#   きっかけ: 手元の Claude Code が、PR や Issue に投稿するときと push するとき
#     1. 秘密鍵で署名し、App 本人であることを証明する
#     2. このリポジトリだけで使える、1時間で切れるトークンを受け取る
#     3. そのトークンで gh か git を実行する
#   結果: 実行した gh か git の出力と終了コード
#
# 使い方: bash .claude/scripts/gh-ai.sh pr comment 5 --body "..."
#         bash .claude/scripts/gh-ai.sh git push -u origin <ブランチ>
# 使う環境変数: KAKEHASHI_AI_KEY_FILE（秘密鍵の場所。なければ ~/.config/gh/kakehashi-ai.pem）
#
# 前提
#   - 秘密鍵の置き方は docs/notes/github-app.md
set -euo pipefail

client_id=Iv23liLuDGE0OQY8NFHG
repo=OkochiDesu/kakehashi-frontend
api=https://api.github.com
key="${KAKEHASHI_AI_KEY_FILE:-$HOME/.config/gh/kakehashi-ai.pem}"

if [ ! -r "$key" ]; then
  echo "エラー: GitHub App の秘密鍵がありません: $key（置き方は docs/notes/github-app.md を参照）" >&2
  exit 1
fi

base64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# 秘密鍵で署名して、App 本人であることを証明するトークン（JWT）を作る。時計のずれに備えて1分前から有効にする
now=$(date +%s)
header=$(printf '{"alg":"RS256","typ":"JWT"}' | base64url)
payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' "$((now - 60))" "$((now + 300))" "$client_id" | base64url)
signature=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$key" -binary | base64url)
jwt="$header.$payload.$signature"

# トークンがプロセスの一覧に出ないよう、curl には標準入力で渡す
call() {
  curl -sS --fail-with-body --max-time 20 -K - "$@" <<< "header = \"Authorization: Bearer $jwt\""
}

if ! installation=$(call "$api/repos/$repo/installation" | jq -er .id); then
  echo "エラー: App のインストールを確認できません。秘密鍵と、$repo へのインストールを確かめてください" >&2
  exit 1
fi

# このリポジトリだけで使える、1時間で切れるトークンを受け取る
if ! token=$(call -X POST "$api/app/installations/$installation/access_tokens" \
  -d "{\"repositories\":[\"${repo#*/}\"]}" | jq -er .token); then
  echo "エラー: App のトークンを受け取れませんでした" >&2
  exit 1
fi

export GH_TOKEN="$token" GH_REPO="$repo"

if [ "${1:-}" = git ]; then
  shift
  # SSH で push すると人間の鍵が使われるため、HTTPS だけを許可する
  export GIT_ALLOW_PROTOCOL=https
  # 最初の空の指定で、人間のログインを使う設定を外す。App のトークンは、github.com にだけ渡す
  exec git -c credential.helper= \
    -c credential.https://github.com.helper='!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f' "$@"
fi

exec gh "$@"
