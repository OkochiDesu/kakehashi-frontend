#!/usr/bin/env bash
# .claude/hooks/ の hook を試す。
#
# 目的
#   hook が止めるべきコマンドを通すと、人間の名前での投稿や、頼んでいない自動実装が起きる。
#   止めなくてよいコマンドを止めると、手元の作業が進まなくなる。
#   コマンドを渡して、止めるかどうかが期待どおりかを数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 偽の秘密鍵と一時フォルダを用意する
#     2. 場面ごとに、Claude Code が hook に渡すのと同じ形の JSON を渡し、止めたかどうかを期待と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .claude/hooks/tests/test-hooks.sh
#
# 前提
#   - 一時フォルダの中だけで動き、コマンドは実行しない
set -u

hooks=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
: > "$work/key.pem"
export KAKEHASHI_AI_KEY_FILE="$work/key.pem" TMPDIR="$work"
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}
run() { # run <hook> <コマンド> [会話の ID] : 止めたら「止める」、通したら「通す」を出す
  jq -n --arg command "$2" --arg session "${3:-s1}" '{session_id: $session, tool_input: {command: $command}}' \
    | bash "$hooks/$1" > "$work/out" 2>&1
  if jq -e '.hookSpecificOutput.permissionDecision == "deny"' "$work/out" > /dev/null 2>&1; then echo 止める; else echo 通す; fi
}
reason() { jq -r .hookSpecificOutput.permissionDecisionReason "$work/out" 2> /dev/null; }

echo "--- gh の投稿を bot の名前にさせる（require-gh-ai.sh）"
check "gh で PR を作ろうとしたら止める" 止める "$(run require-gh-ai.sh 'gh pr create --title t --body b')"
check "gh-ai.sh なら通す" 通す "$(run require-gh-ai.sh 'bash .claude/scripts/gh-ai.sh pr create --title t')"
check "文章の中の gh pr create では止めない" 通す "$(run require-gh-ai.sh 'echo "gh pr create"')"
check "ヒアドキュメントの中の gh pr create では止めない" 通す "$(run require-gh-ai.sh $'cat <<EOF\ngh pr create\nEOF')"
check "\$(...) の中の gh pr comment は止める" 止める "$(run require-gh-ai.sh 'echo "$(gh pr comment 5 --body x)"')"
check "鍵がなければ止めない" 通す "$(KAKEHASHI_AI_KEY_FILE="$work/none" run require-gh-ai.sh 'gh pr create')"

echo "--- 自動実装を始める操作を止める（check-before-post.sh）"
for command in \
  'gh issue edit 5 --add-label "Issue_Workflows実行依頼"' \
  "bash .claude/scripts/gh-ai.sh issue edit 5 --add-label 'Issue_Workflows実行依頼'" \
  'gh issue create --title t --body b --label Issue_Workflows実行依頼' \
  'gh api --method POST repos/o/r/issues/5/labels -f "labels[]=Issue_Workflows実行依頼"' \
  'gh workflow run ai-implement.yml -f issue_number=5' \
  'gh workflow run -R o/r ai-implement' \
  'gh workflow run --ref main ai-implement.yml -f issue_number=5' \
  'gh workflow run -r main "ai-implement.yml"' \
  'gh workflow run --ref=main -f issue_number=5 ai-implement.yml' \
  'gh workflow run "ai-implement.yml" -f issue_number=5' \
  "gh workflow run 'Issue - AI implement' -f issue_number=5" \
  'gh api --method POST "repos/o/r/actions/workflows/ai-implement.yml/dispatches" -f ref=main' \
  'gh api --method POST repos/o/r/actions/workflows/ai-implement.yml/dispatches -f ref=main'; do
  check "止める: $command" 止める "$(run check-before-post.sh "$command")"
  check "もう一度実行しても止める: $command" 止める "$(run check-before-post.sh "$command")"
done
check "ラベルを付けるときは、理由に CLAUDE.md を挙げる" true "$(run check-before-post.sh 'gh issue edit 5 --add-label "Issue_Workflows実行依頼"' > /dev/null; reason | grep -q 'ラベルは人間が付けます' && echo true)"
for command in \
  'gh issue list -l "Issue_Workflows実行依頼"' \
  'gh issue edit 5 --add-label "Issue_確認待ち" --remove-label Issue_作成中' \
  'gh run list --workflow ai-implement.yml' \
  'gh workflow run ai-review.yml -f pr_number=35' \
  'gh workflow run "ai-review.yml"' \
  'gh api repos/o/r/actions/workflows/ai-implement.yml/runs' \
  'echo "gh workflow run ai-implement.yml"'; do
  check "通す: $command" 通す "$(run check-before-post.sh "$command")"
done
run check-before-post.sh "bash .claude/scripts/gh-ai.sh issue create --label Issue_確認待ち --title t --body 'Issue_Workflows実行依頼 を付けてください'" > /dev/null
check "本文にラベルの名前があるだけなら、ラベルの理由では止めない" false "$(reason | grep -q 'ラベルは人間が付けます' && echo true || echo false)"

echo "--- 投稿の前に書き方を確かめさせる（check-before-post.sh）"
comment="bash .claude/scripts/gh-ai.sh pr comment 5 --body '直しました'"
check "初めての投稿は止める" 止める "$(run check-before-post.sh "$comment")"
check "止めた理由に、tech-writing の「必ず守ること」を書く" 5 "$(reason | grep -c '^- ')"
check "同じ投稿をもう一度実行したら通す" 通す "$(run check-before-post.sh "$comment")"
check "通した後に同じ投稿をしたら、また止める" 止める "$(run check-before-post.sh "$comment")"
check "別の会話では、同じ投稿も初めてとして止める" 止める "$(run check-before-post.sh "$comment" s2)"
check "文章を直した投稿は、また止める" 止める "$(run check-before-post.sh "bash .claude/scripts/gh-ai.sh pr comment 5 --body '直しました。'")"
for command in \
  'bash .claude/scripts/gh-ai.sh pr create --title t --body-file f.md' \
  'bash .claude/scripts/gh-ai.sh pr edit 36 --body-file f.md' \
  'gh issue edit 5 --title "新しい題"' \
  'bash .claude/scripts/gh-ai.sh issue comment 5 --body x' \
  'bash .claude/scripts/gh-ai.sh api --method POST repos/o/r/pulls/36/comments/1/replies -f body="x"' \
  'gh pr review 5 --comment --body x' \
  'bash .claude/scripts/gh-ai.sh api --method POST repos/o/r/pulls/36/comments/1/replies -f "body=$(cat reply.md)"' \
  "bash .claude/scripts/gh-ai.sh api --method POST repos/o/r/pulls/36/comments/1/replies -f 'body=x'" \
  'bash .claude/scripts/gh-ai.sh api graphql -f query="mutation { addPullRequestReviewThreadReply(input: {body: \"x\"}) { comment { id } } }"'; do
  check "初めては止める: $command" 止める "$(run check-before-post.sh "$command" s3)"
done
for command in \
  'bash .claude/scripts/gh-ai.sh git push -u origin feat/a' \
  'gh pr view 36 --json body' \
  'gh api repos/o/r/pulls/36/comments --jq ".[].body"' \
  'gh api graphql -f query="mutation { resolveReviewThread }"' \
  "echo 'bash .claude/scripts/gh-ai.sh pr create'" \
  'git commit -m "docs: 直す"'; do
  check "通す: $command" 通す "$(run check-before-post.sh "$command" s4)"
done

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
