#!/usr/bin/env bash
# Claude が選んだ改善を確かめて Issue にし、自動実装（ai-implement.yml）を始める。
#
# 目的
#   毎日の改善は、人間が Issue を読まずに実装が始まる。Claude の答えをそのまま信じず、頼んでよい範囲かを機械で確かめてから渡す。
#
# 全体の流れ
#
#   きっかけ: daily-improve.yml の create ジョブ
#     1. 直すところがなければ、理由を表示して終わる
#     2. トークンや秘密鍵の形の文字列があれば止める
#     3. 変えるファイルが、文書の追加と変更か、テストの追加だけかを確かめる … pr-impact/files-to-review.jq
#     4. 書かれた「追加」「変更」が、今のファイルの有無と合うかを確かめる
#     5. 前の改善の Issue が開いていないか、もう一度確かめる（このジョブだけを再実行すると、select ジョブの確認を通らないため）
#     6. Issue を作り、自動実装を始める
#   結果: 2から5で当てはまらなければ、Issue を作らずに終了コード 1。自動実装を始められなければ、Issue を残して終了コード 1
#
# 使い方: bash .github/scripts/daily-improve/create-issue.sh
# 使う環境変数: GH_TOKEN、GH_REPO、LABEL、PROPOSAL（Claude の答えの JSON）と、GitHub Actions が用意する GITHUB_*
#
# 前提
#   - リポジトリの一番上のフォルダで動かす
#   - 標準のトークンで作る。自動実装は、作った人とラベルで、毎日の改善の Issue かを確かめる（ai-implement/confirm-start.sh）
#   - 実装した Claude が範囲の外のファイルを変えたときは、PR に「PR_確認待ち」が付き、自動ではマージしない
set -euo pipefail

if [ "$(jq -r .found <<< "$PROPOSAL")" != true ]; then
  echo "::notice::今日は直すところがありませんでした: $(jq -r '.reason | gsub("[\r\n]"; " ")' <<< "$PROPOSAL")"
  exit 0
fi

if grep -qE 'sk-ant-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9_]{20}|github_pat_[A-Za-z0-9_]{20}|-----BEGIN [A-Z ]*PRIVATE KEY-----' <<< "$PROPOSAL"; then
  echo "::error::Claude の答えに、トークンや秘密鍵のような文字列が含まれているため、中止しました"
  exit 1
fi

# 題名、目的、変えるファイル、完了の条件のどれかが空なら、頼む内容が決まらない
if ! jq -e '([.title, .goal] | all(test("[^[:space:]]"))) and (.changes | length > 0) and (.acceptance | length > 0)' <<< "$PROPOSAL" > /dev/null; then
  echo "::error::Claude の答えに、題名、目的、変えるファイル、完了の条件のどれかがないため、中止しました"
  exit 1
fi

outside=$(jq -r '[.changes[] | {filename: .path, status}]' <<< "$PROPOSAL" | jq -rf "$(dirname "$0")/../pr-impact/files-to-review.jq")
# TODO は人間が決めた予定なので、毎日の改善では変えない。.github/ の文書（docs/ と status.md）は対象にする。ラベルの一覧とひな形は、任せてよいファイルだが、毎日の改善の対象は文書とテストだけなので除く
outside+=$'\n'$(jq -r '.changes[].path | select(. == "docs/TODO.md" or (startswith(".github/") and (test("^\\.github/(docs/.+|status)\\.md$") | not)) or test("//|(^|/)\\.\\.?(/|$)|[\\p{Cc}`]"))' <<< "$PROPOSAL")
if [ -n "${outside//[[:space:]]/}" ]; then
  echo "::error::頼んでよい範囲の外のファイルが含まれているため、中止しました: $(tr '\n' ' ' <<< "$outside")"
  exit 1
fi
while IFS=$'\t' read -r status path; do
  if { [ "$status" = added ] && [ -e "$path" ]; } || { [ "$status" = modified ] && [ ! -f "$path" ]; }; then
    echo "::error::${path} は「${status}」と書かれていますが、今のファイルの有無と合わないため、中止しました"
    exit 1
  fi
done < <(jq -r '.changes[] | [.status, .path] | @tsv' <<< "$PROPOSAL")

open=$(gh issue list --state open --label "$LABEL" --limit 100 --json author,url \
  | jq -r '[.[] | select(.author.login == "app/github-actions") | .url] | join("、")')
if [ -n "$open" ]; then
  echo "::error::前の改善の Issue が開いているため、新しく作りませんでした: ${open}。まだ実装が始まっていなければ、その Issue に「Issue_Workflows実行依頼」を付けると始まります"
  exit 1
fi

title="[AI] $(jq -r '.title | gsub("[\r\n]"; " ")' <<< "$PROPOSAL")"
body=$(jq -r '
  "### 目的", "", .goal, "",
  "### 作るもの・変更するもの", "", (.changes[] | "- `\(.path)`（\(if .status == "added" then "新しく作る" else "変更" end)）: \(.what)"), "",
  "### 完了の条件", "", (.acceptance[] | "- \(.)"), "- `mise run build` と `bash .github/scripts/ci/check-docs.sh` が成功する", "",
  "### やらないこと", "",
  "- 上に書いたファイル以外の変更。必要だと分かったときは、変えずに `.ai/followups/` に書く",
  "- 構成の地図の説明（`docs/map/extra.json`）の変更。説明が足りなくても、`.ai/followups/` に書かない",
  "", "---",
  "毎日の改善（`daily-improve.yml`）で、AI が選んで作った Issue です。自動実装は、もう始まっています。見送るときは、PR を閉じてから、この Issue を「Close as not planned」で閉じてください。"
' <<< "$PROPOSAL")

url=$(gh issue create --title "$title" --body "$body" --label "$LABEL" --label "Issue_確認待ち" --assignee "$GITHUB_REPOSITORY_OWNER")
echo "作った Issue: ${url}"
if ! gh workflow run ai-implement.yml --ref main -f "issue_number=${url##*/}"; then
  echo "::error::Issue は作りましたが、自動実装を始められませんでした。${url} に「Issue_Workflows実行依頼」を付けると始まります"
  exit 1
fi
