#!/usr/bin/env bash
# Claude が gh で PR や Issue に投稿しようとしたら止め、gh-ai.sh（bot の名前で投稿する）を使うよう Claude に伝える。
#
# 目的
#   手元の Claude が gh をそのまま使うと、人間のアカウントで投稿され、誰が書いたか分からなくなる。
#   ルールに書くだけでは忘れることがあるので、仕組みで止める。
#
# 全体の流れ
#
#   きっかけ: Claude が Bash でコマンドを実行する直前（.claude/settings.json の PreToolUse）
#     1. 秘密鍵があるか確かめる。なければ自分のアカウントで投稿するので、止めない
#     2. コマンドから、文章やコメントなど、実行されない部分を除く
#     3. 残りに、gh での投稿があるか調べる
#   結果: 投稿があれば、止める指示と理由を標準出力に書く。終了コードは常に 0
#
# 前提
#   - 人間への確認は出さない。読み取りのコマンドと git には影響しない
#   - 実行されない部分を除く処理（strip-text.awk）は、check-before-post.sh と共有している。試験は tests/test-hooks.sh

# 鍵がない環境では自分のアカウントで投稿するので、止めない
[ -r "${KAKEHASHI_AI_KEY_FILE:-$HOME/.config/gh/kakehashi-ai.pem}" ] || exit 0

command=$(jq -r '.tool_input.command // empty' 2> /dev/null) || exit 0

# 文章の中の「gh pr create」に反応しないよう、実行されない部分を除く
code=$(awk -f "$(dirname "$0")/strip-text.awk" <<< "$command")

# 行の先頭か、; & | ( の直後にある gh だけを対象にする。
# GH_REPO=... や env が前に付いた形と、-R / --repo が途中に入った形も対象にする
space='[[:space:]]+'
value='[^[:space:]]*'
prefix="((env|command|exec|time)${space}|[A-Za-z_][A-Za-z0-9_]*=${value}${space})*"
repo="(${space}(-R|--repo)(${space}|=)?${value})*"
post="(pr${repo}${space}(create|comment|review)|issue${repo}${space}(create|comment))"
if grep -qE "(^|[;&|(])[[:space:]]*${prefix}gh${repo}${space}${post}([[:space:];&|)]|\$)" <<< "$code"; then
  jq -n '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny",
    permissionDecisionReason: "gh での投稿は人間の名前になります。gh を bash .claude/scripts/gh-ai.sh に置き換えて、同じ引数で実行し直してください（例: bash .claude/scripts/gh-ai.sh pr create ...）。"}}'
fi
exit 0
