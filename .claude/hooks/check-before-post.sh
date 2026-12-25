#!/usr/bin/env bash
# Claude が PR や Issue に投稿する前に一度止め、文章の書き方を確かめさせる。自動実装を始める操作は、いつも止める。
#
# 目的
#   書き方の規約（tech-writing スキル）は、会話が長くなって前半が要約されると、Claude の手元から消える。
#   そのまま投稿すると、作業中に作った言葉など、読む人に伝わらない文章が残る。
#   投稿のたびに規約を見せ、照らし合わせてから投稿させる。
#   また、「Issue_Workflows実行依頼」ラベルは人間が付けると決めているが（CLAUDE.md）、手元の Claude は人間の gh のログインも使える。
#   ルールに書くだけでは忘れることがあるので、ラベルを付ける操作と、自動実装を手動で始める操作を止める。
#
# 全体の流れ
#
#   きっかけ: Claude が Bash でコマンドを実行する直前（.claude/settings.json の PreToolUse）
#     1. コマンドから、文章など実行されない部分を除く（strip-text.awk）
#     2. 「Issue_Workflows実行依頼」ラベルを付ける操作か、自動実装（ai-implement.yml）を手動で始める操作なら、止める
#     3. PR や Issue の作成と編集、コメント、返信なら、初めての内容のときだけ止め、tech-writing スキルの「必ず守ること」を見せる。
#        同じコマンドをもう一度実行したら、照らし合わせたとみなして止めない
#   結果: 止めるときは、止める指示と理由を標準出力に書く。終了コードは常に 0
#
# 前提
#   - 人間への確認は出さない。読み取りのコマンドと git には影響しない
#   - 一度止めたコマンドは、会話ごとに一時フォルダへ記録する（${TMPDIR:-/tmp}/claude-check-before-post/）
#   - ラベルの値は、コマンドの中に直接書いたものだけを調べる。ファイルから読ませた値は調べられない
#   - 自動実装のワークフローは、ファイル名（ai-implement.yml）と表示名（Issue - AI implement）で調べる。数字の ID で指定したものは調べられない

input=$(cat)
command=$(jq -r '.tool_input.command // empty' <<< "$input" 2> /dev/null) || exit 0
[ -n "$command" ] || exit 0
session=$(jq -r '.session_id // "unknown"' <<< "$input" | tr -c 'A-Za-z0-9_-' _)
here=$(dirname "$0")

deny() { # deny <理由>
  jq -n --arg reason "$1" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
  exit 0
}

# 文章の中に「gh pr create」などと書いただけでは反応しないよう、実行されない部分を除く
code=$(awk -f "$here/strip-text.awk" <<< "$command")

space='[[:space:]]+'
value='[^[:space:]]*'
repo="(${space}(-R|--repo)(${space}|=)?${value})*"
# gh か gh-ai.sh を、行の先頭か ; & | ( の直後で呼んだものだけを対象にする
caller="(^|[;&|(])[[:space:]]*(((env|command|exec|time)${space}|[A-Za-z_][A-Za-z0-9_]*=${value}${space})*gh|(bash${space})?${value}gh-ai\.sh)${repo}${space}"

# ラベルの名前は引用符の中にあり、上で除いてしまうので、元のコマンドから値を取り出す
labels=$(grep -oE "(--add-label|--label|-l)(=|${space})(\"[^\"]*\"|'[^']*'|[^[:space:]]+)|labels(\[\])?=(\"[^\"]*\"|'[^']*'|[^[:space:]]+)" <<< "$command" || true)
# 一覧の絞り込み（gh issue list -l ...）は止めない。作成、編集、gh api だけを調べる
if grep -qE "${caller}((issue|pr)${repo}${space}(create|edit)|api)([[:space:]]|\$)" <<< "$code" && grep -qF Issue_Workflows実行依頼 <<< "$labels"; then
  deny "「Issue_Workflows実行依頼」ラベルは人間が付けます（CLAUDE.md）。付けると自動実装が始まり、持ち主の Claude の利用枠を使います。ラベルを付けずに、依頼した人に付けてもらうよう伝えてください。"
fi
# gh workflow run と、gh api での dispatches への書き込みを止める。実行の一覧などを読む操作は止めない。
# gh を呼んでいるかは $code で、ワークフローの名前とパスは引用符で囲まれることがあるので、元のコマンドで調べる。
# gh workflow run はオプションを名前の前にも後にも書けるので、名前の位置は決めず、コマンドのどこかにあれば止める
quote="[\"']?"
if { grep -qE "${caller}workflow${repo}${space}run" <<< "$code" \
  && grep -qE "(^|[\"'[:space:]=/])(ai-implement(\.yml)?|Issue - AI implement)([\"'[:space:];&|)]|\$)" <<< "$command"; } \
  || { grep -qE "${caller}api([[:space:]]|\$)" <<< "$code" && grep -qF ai-implement.yml/dispatches <<< "$command"; }; then
  deny "自動実装（ai-implement.yml）は、人間が「Issue_Workflows実行依頼」ラベルを付けて始めます（CLAUDE.md）。手動で始めずに、依頼した人に頼んでください。"
fi

# 投稿の操作。編集と gh api では、本文かタイトルを送るものだけを対象にする（ラベルや担当者だけの変更は止めない）。
# gh api の body= は引用符で囲まれることがあるので、元のコマンドで調べる。GraphQL は、本文を送る書き込み（mutation）だけを対象にする
text="([^;&|]*${space}(-t|-b|-F|--title|--body|--body-file)(${space}|=))"
post="(((pr|issue)${repo}${space}(create|comment)|pr${repo}${space}review)([[:space:];&|)]|\$)|(pr|issue)${repo}${space}edit${text})"
if grep -qE "${caller}${post}" <<< "$code"; then
  :
elif grep -qE "${caller}api([[:space:]]|\$)" <<< "$code" \
  && { grep -qE "(-f|-F|--field|--raw-field)(${space}|=)${quote}(body|title)=" <<< "$command" \
    || { grep -qw mutation <<< "$command" && grep -qw body <<< "$command"; }; }; then
  :
else
  exit 0
fi

state="${TMPDIR:-/tmp}/claude-check-before-post/${session}"
mkdir -p "$state"
key="$state/$(printf '%s' "$command" | sha256sum | cut -c1-32)"
if [ -e "$key" ]; then
  rm -f "$key"
  exit 0
fi
: > "$key"

rules=$(awk '/^## 必ず守ること/ { on = 1; next } /^## / { on = 0 } on && /^- /' "$here/../skills/tech-writing/SKILL.md")
deny "投稿する前に、文章を tech-writing スキルの「必ず守ること」と照らし合わせてください。
${rules}
直すところがなければ、同じコマンドをそのままもう一度実行してください。直したときは、直したコマンドを実行してください（もう一度ここで止まります）。
PR の本文、Issue、レビューコメントを書くときは、.claude/skills/tech-writing/SKILL.md の「手順」の表にある章も読んでください。"
