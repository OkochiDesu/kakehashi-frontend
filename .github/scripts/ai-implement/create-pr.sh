#!/usr/bin/env bash
# Claude が書いた変更を検査し、コミットして PR を作る。
#
# 目的
#   Claude に書き込みの権限を渡すと、指示の誤りや悪意のある指示で、リポジトリを書き換えられるおそれがある。
#   commit から PR の作成までを、決まった処理だけを行うこのスクリプトに任せる。
#
# 全体の流れ
#
#   きっかけ: ai-implement.yml の publish ジョブ。implement ジョブの成果物を受け取った後
#     1. トークンや秘密鍵の形をした文字列があれば、公開せずに止める
#     2. 変更がなければ、Issue で知らせて終わる
#     3. Claude に変えさせないファイルの変更があれば止める … scripts/config-files/filter-config-files.sh
#     4. コミットして push し、PR を作る
#     5. 確認が必要な点から Issue を作り、PR で知らせる … create-followup-issues.sh
#   結果: PR の URL を、ステップの出力 pr_url に書く。3で止めたときは、理由を reason に書く。確認用の Issue を作れなかったときは、PR を作った後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-implement/create-pr.sh
# 使う環境変数: GH_TOKEN、ISSUE_NUMBER、BRANCH、BASE_BRANCH、RUNNER_TEMP と、GitHub Actions が用意する GITHUB_*
#
# 前提
#   - 書き込みの権限を持つので、main から取り出したこのファイルだけを実行し、Claude の変更は作業フォルダに展開しない
set -eu

handoff="$RUNNER_TEMP/handoff"
patch="$handoff/changes.patch"
summary="$handoff/summary.md"

# ファイル名も調べる（成果物をダウンロードした人に見えるため）
names="$RUNNER_TEMP/names.txt"
find "$handoff" > "$names"

# 見つからなかったとき（grep の終了コードが 1）だけ先へ進む。読み取りに失敗したとき（2 以上）も止める
stop_if_found() {
  local message="$1" status=0
  shift
  grep -rqa "$@" || status=$?
  if [ "$status" -eq 0 ]; then
    echo "::error::${message}"
    exit 1
  elif [ "$status" -ne 1 ]; then
    echo "::error::成果物を調べられなかったため、中止しました"
    exit 1
  fi
}

# トークンや秘密鍵の形をした文字列があれば、公開せずに止める（implement の検査との二重の確認）
stop_if_found "成果物に、トークンや秘密鍵のような文字列が含まれているため、中止しました" \
  -E 'sk-ant-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9_]{20}|github_pat_[A-Za-z0-9_]{20}|-----BEGIN [A-Z ]*PRIVATE KEY-----' \
  "$handoff" "$names"

# 先頭の「[AI]」と「要確認:」は、PR のタイトルでは重複するので除く
title=$(gh issue view "$ISSUE_NUMBER" --json title --jq '.title')
title=$(printf '%s' "$title" | sed -E 's/^((\[AI\]|要確認:)[[:space:]]*)+//')
title="${title:-Issue #${ISSUE_NUMBER} の対応}"

run_url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"

# 確認が必要な点から Issue を作り、知らせる文を $followup_comment に書く。作れなかったものがあっても先へ進み、最後に失敗にする
followup_comment="$RUNNER_TEMP/followup-comment.md"
followup_failed=0
create_followups() {
  bash .github/scripts/ai-implement/create-followup-issues.sh "$handoff/followups" "$1" "$title" > "$followup_comment" || followup_failed=1
}

if [ ! -s "$patch" ]; then
  create_followups "ファイルの変更なし"
  comment="$RUNNER_TEMP/comment.md"
  {
    echo "AI が作業しましたが、ファイルの変更はありませんでした。"
    echo
    if [ -s "$followup_comment" ]; then
      cat "$followup_comment"
    else
      echo "Issue の内容を見直し、「Issue_Workflows実行依頼」ラベルをもう一度付けてください。"
    fi
  } > "$comment"
  gh issue comment "$ISSUE_NUMBER" --body-file "$comment"
  exit "$followup_failed"
fi

# コミット対象（インデックス）にだけ取り込み、作業フォルダのファイルは書き換えない
git switch -c "$BRANCH"
git apply --cached "$patch"

changed=$(git diff --cached --no-renames --name-only)
# パイプでつなぐと、一覧を調べられなかったときに気づけないので、分けて実行する
human_only=$(bash "$(dirname "$0")/../config-files/filter-config-files.sh" human-only <<< "$changed")
if [ -n "$human_only" ]; then
  human_only=$(sed 's/.*/`&`/' <<< "$human_only" | paste -sd, | sed 's/,/、/g')
  reason="AI に変更させないファイル（${human_only}）が変更に含まれていたため、PR を作りませんでした。このファイルの変更は、手元の Claude Code に頼んでください。"
  echo "::error::${reason}"
  echo "reason=${reason}" >> "$GITHUB_OUTPUT"
  exit 1
fi

git config user.name "kakehashi-ai[bot]"
git config user.email "370975753+kakehashi-ai[bot]@users.noreply.github.com"
# 種類は Claude が選ぶ。決めた語でなければ chore にする（種類の意味は docs/rules/commit-message.md）
type=$(tr -d '[:space:]' 2> /dev/null < "$handoff/commit-type.txt" || true)
case "$type" in
  feat | fix | refactor | test | docs | ci | build | chore) ;;
  *) type=chore ;;
esac
git commit -m "${type}: ${title} (#${ISSUE_NUMBER})"
git push origin "HEAD:refs/heads/${BRANCH}"

body="$RUNNER_TEMP/pr-body.md"
{
  echo "Closes #${ISSUE_NUMBER}"
  echo
  cat "$summary"
  echo
  echo "---"
  echo "この PR は GitHub Actions 上の Claude Code が作成しました（[実行ログ](${run_url})）。マージ前に内容を確認してください。"
} > "$body"

pr_url=$(gh pr create --base "$BASE_BRANCH" --head "$BRANCH" --title "AI: ${title}" --body-file "$body" --assignee "$GITHUB_REPOSITORY_OWNER")
echo "pr_url=${pr_url}" >> "$GITHUB_OUTPUT"
gh issue comment "$ISSUE_NUMBER" --body "PR を作成しました: ${pr_url}"

# 人間は PR だけを見ればよいように、作った Issue は PR で知らせる
create_followups "$pr_url"
if [ -s "$followup_comment" ]; then
  gh pr comment "$pr_url" --body-file "$followup_comment"
fi
exit "$followup_failed"
