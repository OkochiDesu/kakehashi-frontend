#!/usr/bin/env bash
# Claude が競合を解消した結果を、main を取り込むコミットにして PR のブランチに push し、PR に知らせる。
#
# 目的
#   Claude に書き込みの権限を渡すと、差分に紛れた悪意のある指示で、リポジトリを書き換えられるおそれがある。
#   push と投稿を、決まった処理だけを行うこのスクリプトに任せる。
#   解消できなかったときは、ラベルとコメントで人間に知らせ、PR がマージできないまま止まっていることに気づけるようにする。
#
# 全体の流れ
#
#   きっかけ: ai-resolve-conflict.yml の publish ジョブ。resolve ジョブの成果物を受け取った後（受け取れなかったときも動く）
#     1. 成果物がない、トークンや秘密鍵の形をした文字列がある、Claude が解消できなかったと答えた、のどれかなら、知らせて終わる
#     2. 解消している間に新しい push があれば、何もせずに終わる。新しい版の CI の開始で、調べ直すため
#     3. PR の版に変更を重ね、次を確かめる。満たさなければ、知らせて終わる
#          - 競合の印（<<<<<<< と >>>>>>>）を足していない
#          - Claude に変えさせないファイルは、main の版と同じ（main から来た変更だけで、Claude は書き換えていない） … scripts/config-files/filter-config-files.sh
#     4. PR の版と main の版を親にした、merge のコミットを作り、push する。拒否されたら、知らせて終わる
#     5. ラベル LABEL を外し、解消した内容を PR のコメントに書く
#   「知らせる」は、ラベル LABEL を付け、理由をコメントに書くこと。付いたラベルは、pr-conflict-scan の scan-conflicts.sh が自動でやり直さない目印にもなる
#   結果: 想定していない失敗（成果物の検査、変更を重ねられない、GitHub への書き込み）は終了コード 1。ほかは 0
#
# 使い方: bash .github/scripts/ai-resolve-conflict/apply-merge.sh
# 使う環境変数: GH_TOKEN、GH_REPO、PR_NUMBER、HEAD_SHA（解消した PR の版）、MAIN_SHA（取り込んだ main の版）、HEAD_BRANCH、
#               LABEL（競合を知らせるラベル）と、GitHub Actions が用意する GITHUB_* と RUNNER_TEMP
#
# 前提
#   - 書き込みの権限を持つので、main から取り出したこのファイルだけを実行し、PR の版は作業フォルダに展開しない
set -euo pipefail

handoff="$RUNNER_TEMP/handoff"
result="$handoff/result.json"
patch="$handoff/changes.patch"
run_url="${GITHUB_SERVER_URL:-https://github.com}/${GH_REPO}/actions/runs/${GITHUB_RUN_ID:-0}"

# 「@名前」で無関係の人に通知しないように、間に見えない文字を入れる
safe() { jq -Rr 'gsub("(?<a>^|[^A-Za-z0-9_/`.-])@(?<b>[A-Za-z0-9])"; "\(.a)@\u200b\(.b)")'; }

give_up() { # give_up <理由> [終了コード]
  echo "::notice::競合を解消できませんでした: $1"
  gh pr edit "$PR_NUMBER" --add-label "$LABEL"
  {
    printf 'main との競合を、AI が解消できませんでした。%s\n\n' "$1"
    printf '人間か手元の Claude Code が、main を取り込んで解消してください。解消すると、ラベル「%s」は自動で外れます。' "$LABEL"
    printf 'AI にやり直させるときは、Actions の「PR - Conflict scan」の「Run workflow」で、PR の番号を指定してください。'
    printf '\n\n[実行ログ](%s)\n' "$run_url"
  } > "$RUNNER_TEMP/give-up.md"
  gh pr comment "$PR_NUMBER" --body-file "$RUNNER_TEMP/give-up.md"
  exit "${2:-0}"
}

head_moved() { [ "$(gh pr view "$PR_NUMBER" --json headRefOid --jq .headRefOid)" != "$HEAD_SHA" ]; }

[ -f "$result" ] && [ -f "$patch" ] || give_up "解消の途中で止まりました。実行ログで理由を確かめてください。"

status=0
grep -rqaE 'sk-ant-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9_]{20}|github_pat_[A-Za-z0-9_]{20}|-----BEGIN [A-Z ]*PRIVATE KEY-----' "$handoff" || status=$?
[ "$status" = 1 ] || give_up "結果に、トークンや秘密鍵のような文字列が含まれているか、調べられなかったため、push しませんでした。" 1

if head_moved; then
  echo "::notice::解消している間に新しい push があったため、やめました。新しい版の CI が始まると、調べ直します"
  exit 0
fi

summary=$(jq -r '.summary // ""' "$result" | safe)
[ "$(jq -r '.resolved' "$result")" = true ] || give_up "Claude の説明: ${summary:-（説明なし）}"

git fetch -q --depth=1 origin "$HEAD_SHA" "$MAIN_SHA"
# 専用のインデックスで組み立て、作業フォルダ（main）には触らない
export GIT_INDEX_FILE="$RUNNER_TEMP/merge-index"
git read-tree "$HEAD_SHA"
git apply --cached "$patch" || give_up "解消した結果を、PR の版に重ねられませんでした。" 1
tree=$(git write-tree)
unset GIT_INDEX_FILE

git diff "$HEAD_SHA" "$tree" > "$RUNNER_TEMP/merge.diff"
if grep -qE '^\+(<<<<<<<|>>>>>>>)( |$)' "$RUNNER_TEMP/merge.diff"; then
  give_up "競合の印（<<<<<<< や >>>>>>>）が残っていたため、push しませんでした。"
fi

# Claude に変えさせないファイルを変える PR は scan-conflicts.sh が除くので、変わるのは main から来た変更だけのはず
changed=$(git -c core.quotePath=false diff-tree -r --no-renames --name-only "$HEAD_SHA" "$tree")
human_only=$(bash "$(dirname "$0")/../config-files/filter-config-files.sh" human-only <<< "$changed")
while IFS= read -r path; do
  [ -n "$path" ] || continue
  if [ "$(git rev-parse -q --verify "$tree:$path" || true)" != "$(git rev-parse -q --verify "$MAIN_SHA:$path" || true)" ]; then
    give_up "AI に変更させないファイル（\`${path}\`）が main の版と違うため、push しませんでした。AI への制限を決めるファイルを、GitHub 上の AI に書き換えさせないためです。"
  fi
done <<< "$human_only"

git config user.name "kakehashi-ai[bot]"
git config user.email "370975753+kakehashi-ai[bot]@users.noreply.github.com"
# git が merge で作るメッセージと同じ形にする（.githooks/commit-msg が「Merge 」で始まるものを通す）
commit=$(git commit-tree "$tree" -p "$HEAD_SHA" -p "$MAIN_SHA" -m "Merge branch 'main' into $HEAD_BRANCH")
if ! git push -q origin "$commit:refs/heads/$HEAD_BRANCH" 2> "$RUNNER_TEMP/push.log"; then
  cat "$RUNNER_TEMP/push.log" >&2
  if head_moved; then
    echo "::notice::push の前に新しい push があったため、やめました。新しい版の CI が始まると、調べ直します"
    exit 0
  fi
  # GitHub App には workflows の権限を渡していないので、main で .github/workflows/ が変わっていると拒否されることがある
  if grep -q 'workflow' "$RUNNER_TEMP/push.log"; then
    give_up "取り込む main に \`.github/workflows/\` の変更が含まれているため、kakehashi-ai[bot] には push が許されませんでした。"
  fi
  give_up "push が拒否されました。" 1
fi
echo "push しました: $commit"

# 手動の実行でやり直したときは、前に付けたラベルが残っている
labels=$(gh pr view "$PR_NUMBER" --json labels --jq '.labels[].name')
if grep -qxF "$LABEL" <<< "$labels"; then
  gh pr edit "$PR_NUMBER" --remove-label "$LABEL"
fi
{
  printf 'main（`%s`）を取り込み、競合を AI が解消しました（%s）。\n\n' "${MAIN_SHA:0:7}" "${commit:0:7}"
  if [ -s "$handoff/conflicts.txt" ]; then
    echo "競合したファイル:"
    sed 's/^/- `/; s/$/`/' "$handoff/conflicts.txt" | safe
    echo
  fi
  printf '%s\n\n' "${summary:-（説明なし）}"
  printf '解消の内容は、このコミットの差分で確かめてください。[実行ログ](%s)\n' "$run_url"
} > "$RUNNER_TEMP/resolved.md"
gh pr comment "$PR_NUMBER" --body-file "$RUNNER_TEMP/resolved.md"
