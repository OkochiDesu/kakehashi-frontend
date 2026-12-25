#!/usr/bin/env bash
# ai-implement/ のスクリプトと、書き込むジョブに渡す前の検査（claude-output/check-handoff.sh）を試す。
#
# 目的
#   実際の GitHub で試すと、Issue や PR が増え、Claude の利用枠も使う。
#   何も書き込まずに、変更で動きが壊れていないかを数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換え、一時フォルダにリポジトリを作る
#     2. 場面ごとにスクリプトを動かし、期待する結果と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-implement/tests/test-ai-implement.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u

root=$(cd "$(dirname "$0")/../../../.." && pwd)
work=$(mktemp -d)
trap 'chmod -R u+rw "$work"; rm -rf "$work"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export ISSUE_NUMBER=9 BRANCH=ai/test BASE_BRANCH=main GITHUB_REPOSITORY_OWNER=tester DAILY_LABEL=Issue_毎日の改善
export GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=1
failures=0
# 検査で見つかるべき文字列。このファイル自体が検査に掛からないように、分けて書く
fake_token="ghp""_aaaaaaaaaaaaaaaaaaaaaaaa"
fake_key="-----BEGIN RSA PRIVATE"" KEY-----"
claude_token="claude-""token-value"
job_token="job-""token-value"

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。呼ばれた内容を $LOG に残し、FAIL_AT 回目の issue create だけ失敗する
mkdir "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
kind="$1 $2"
case "$kind" in
  "issue view")
    if [ "${4:-}" = --json ] && [ "${5:-}" = author,labels,state ]; then echo "$DAILY_ISSUE"; exit; fi
    if [ "${5:-}" = body,labels ]; then
      if [ -n "${FAIL_BODY:-}" ]; then exit 1; fi
      jq -n --arg body "$ISSUE_TITLE" --argjson labels "${ISSUE_LABELS:-[]}" '{body: $body, labels: ($labels | map({name: .}))}'
      exit
    fi
    if [ -n "${ISSUE_LABELS:-}" ]; then jq "{labels: map({name: .})}" <<< "$ISSUE_LABELS"; exit; fi
    if [ -n "${ISSUE_BODY:-}" ]; then jq -Rs '{title: "t", body: .}' "$ISSUE_BODY"; else echo "$ISSUE_TITLE"; fi
    exit ;;
  "issue create")
    echo x >> "$LOG.count"
    number=$(wc -l < "$LOG.count")
    if [ "$number" -eq "${FAIL_AT:-0}" ]; then exit 1; fi
    echo "https://example.com/issues/$number" ;;
  "pr list") cat "$PRS"; exit ;;
  "api --paginate") cat "$EVENTS"; exit ;;
  "pr create") echo "https://example.com/pull/99" ;;
esac
{
  echo ">>> gh $*"
  while [ $# -gt 0 ]; do [ "$1" = --body-file ] && cat "$2"; shift; done
} >> "$LOG"
GH
chmod +x "$work/bin/gh"

# 新しいリポジトリと受け渡しのフォルダを用意する。続けて handoff の中身を作り、create_pr を呼ぶ
setup() {
  dir="$work/$1"
  handoff="$dir/tmp/handoff"
  mkdir -p "$dir/repo" "$handoff"
  git init -q --bare "$dir/origin.git"
  cp -R "$root/.github" "$root/docs" "$dir/repo/"
  cd "$dir/repo" || exit 1
  git init -q && git add -A && git commit -qm init && git remote add origin "$dir/origin.git"
  printf '## 見てほしい点\n\nなし\n' > "$handoff/summary.md"
  : > "$handoff/changes.patch"
}
save_patch() { git add -A && git diff --cached --binary > "$handoff/changes.patch" && git reset -q --hard; }
change_docs() { echo x >> docs/TODO.md; git rm -q docs/notes/README.md; save_patch; }
followup() { mkdir -p "$handoff/followups"; cat > "$handoff/followups/$1"; }
create_pr() { # create_pr <Issue のタイトル>
  LOG="$dir/log"
  : > "$LOG"
  LOG="$LOG" ISSUE_TITLE="$1" RUNNER_TEMP="$dir/tmp" GITHUB_OUTPUT="$dir/pr-output" PATH="$work/bin:$PATH" bash "$root/.github/scripts/ai-implement/create-pr.sh" > "$dir/out" 2>&1
  status=$?
  created=$(grep -c '^>>> gh issue create' "$LOG")
}
log_has() { if grep -qF -- "$1" "$LOG"; then echo あり; else echo なし; fi; }

echo "--- PR を作る"
setup normal; change_docs; create_pr "[AI] 手順を消す"
check "確認なし: 成功する" "0/0" "$status/$created"
check "タイトルから [AI] を除く" あり "$(log_has '--title AI: 手順を消す --body-file')"
check "ファイルの削除もコミットする" "docs/notes/README.md" "$(git --git-dir="$dir/origin.git" show --diff-filter=D --name-only --format= ai/test)"
check "PR の URL を finish ジョブに渡す" "pr_url=https://example.com/pull/99" "$(cat "$dir/pr-output")"
setup prefix; change_docs; create_pr "要確認: [AI] 手順"
check "続いている接頭辞をまとめて除く" あり "$(log_has '--title AI: 手順 --body-file')"
setup nochange; create_pr t
check "変更も確認もなし: ラベルの付け直しを案内する" "0/あり" "$status/$(log_has 'ラベルをもう一度付けてください')"
check "変更なし: PR の URL は渡さない" なし "$([ -s "$dir/pr-output" ] && echo あり || echo なし)"
setup workflow; echo x >> .github/workflows/ci.yml; save_patch; create_pr t
check "Claude に変えさせないファイルの変更: 何も公開せずに止まる" "1/" "$status/$(cat "$LOG")"
check "止めた理由に、ファイルの名前を書いて finish ジョブに渡す" 1 "$(grep -cF 'reason=AI に変更させないファイル（`.github/workflows/ci.yml`）' "$dir/pr-output")"
setup config; echo x >> .github/README.md; save_patch; create_pr t
check "ほかの設定の変更: PR を作る" "0/.github/README.md" "$status/$(git --git-dir="$dir/origin.git" show --name-only --format= ai/test)"

subject() { git --git-dir="$dir/origin.git" log -1 --format=%s ai/test; }
setup type; change_docs; echo docs > "$handoff/commit-type.txt"; create_pr "[AI] 手順"
check "Claude が選んだ種類を、コミットメッセージの先頭に付ける" "docs: 手順 (#9)" "$(subject)"
setup notype; change_docs; create_pr "[AI] 手順"
check "種類のファイルがなければ chore にする" "0/chore: 手順 (#9)" "$status/$(subject)"
setup badtype; change_docs; printf 'docs\n\nCloses #1\n' > "$handoff/commit-type.txt"; create_pr "[AI] 手順"
check "決めた語でなければ chore にする" "chore: 手順 (#9)" "$(subject)"

echo "--- 確認用の Issue を作る"
setup one; change_docs; followup 1.md < .github/followup-issue.md; create_pr t
check "1件: Issue を作り、PR で知らせる" "0/1/あり" "$status/$created/$(log_has '- https://example.com/issues/1')"
check "見出しがそろっていれば警告しない" なし "$(log_has '見出しがありませんでした')"
setup only; followup 1.md < .github/followup-issue.md; create_pr t
check "変更なしで1件: 確認用の Issue へ案内する" "0/1/なし" "$status/$created/$(log_has 'ラベルをもう一度付けてください')"
check "確認用の Issue に「Issue_確認待ち」を付ける" あり "$(log_has '--label Issue_確認待ち')"
setup many; change_docs; for i in 1 2 3 4 5 6 7; do echo "# t$i" | followup "$i.md"; done; create_pr t
check "7件: 5件で止め、残りがあることを知らせる" "0/5/あり" "$status/$created/$(log_has '5件を超えた')"
setup empty; change_docs; echo なし | followup 1.md; echo なし。 | followup 2.md; printf ' \n\n' | followup 3.md; : | followup 4.md; create_pr t
check "「なし」や空だけのファイル: 作らない" "0/0" "$status/$created"
setup fail; change_docs; for i in 1 2 3; do echo "# t$i" | followup "$i.md"; done; FAIL_AT=2 create_pr t
check "2件目の作成に失敗: 残りを作り、知らせてから失敗にする" "1/2/あり/あり" "$status/$created/$(log_has '- https://example.com/issues/3')/$(log_has 'Issue を作れませんでした: t2')"
setup allfail; echo "# t1" | followup 1.md; FAIL_AT=1 create_pr t
check "すべて作成に失敗: Issue へ案内しない" "1/0/なし" "$status/$created/$(log_has '次の Issue で判断し')"

check "2件目の作成に失敗しても、PR の URL は渡す" あり "$([ -s "$work/fail/pr-output" ] && echo あり || echo なし)"

echo "--- 続きを別の Issue に引き継いだか"
handed() { # handed <説明> <期待（終了コード/引き継いだか/元の Issue で閉じると知らせたか）>
  check "$1" "$2" "$status/$(sed -n 's/^handed_over=//p' "$dir/pr-output" 2> /dev/null)/$(log_has 'この Issue は閉じます')"
}
setup handed-one; echo "# t1" | followup 1.md; create_pr t; handed "変更なしで、続きの Issue を作れた: 引き継いだ" 0/true/あり
setup handed-none; create_pr t; handed "変更も続きの Issue もない: 引き継いでいない" 0//なし
setup handed-pr; change_docs; echo "# t1" | followup 1.md; create_pr t; handed "PR ができた: 引き継ぎとは扱わない" 0//なし
setup handed-fail; for i in 1 2; do echo "# t$i" | followup "$i.md"; done; FAIL_AT=2 create_pr t; handed "続きの Issue を1件作れなかった: 引き継いでいない" 1//なし
setup handed-many; for i in 1 2 3 4 5 6; do echo "# t$i" | followup "$i.md"; done; create_pr t; handed "5件を超えて作れない続きがある: 引き継いでいない" 0//なし
setup handed-codeql; echo "# t1" | followup 1.md; create_pr "<!-- codeql-alert:3 -->"; handed "CodeQL のアラートの Issue: 閉じない" 0//なし

setup handed-running; echo "# t1" | followup 1.md; ISSUE_LABELS='["bug"]' create_pr t; handed "ほかのラベルだけが付いている: 引き継いだ" 0/true/あり
setup handed-again; echo "# t1" | followup 1.md; ISSUE_LABELS='["bug","Issue_Workflows実行依頼"]' create_pr t; handed "実行中に「Issue_Workflows実行依頼」を付け直した: 閉じない" 0//なし
setup handed-nosummary; echo "# t1" | followup 1.md; : > "$handoff/no-summary"; create_pr t; handed "Claude が要約を書かずに終わった: 閉じない" 0//なし
check "作業が途中の可能性があることを、元の Issue に書く" あり "$(log_has '作業が途中の可能性があります')"
setup handed-unread; echo "# t1" | followup 1.md; FAIL_BODY=1 create_pr t; handed "本文とラベルを読めない: 閉じない" 0//なし
check "本文とラベルを読めなくても、続きの Issue の一覧を元の Issue に残す" あり "$(sed -n '/^>>> gh issue comment 9 /,$p' "$LOG" | grep -qF -- '- https://example.com/issues/1' && echo あり || echo なし)"

echo "--- 確認用の Issue の「進め方」"
label_guide='その後、右の「Labels」で「Issue_Workflows実行依頼」を付けると実装が始まります'
local_guide='手元の Claude Code にこの Issue の番号を伝えてください'
guide() { # guide <説明> <期待（ラベル/手元）> <「作るもの・変更するもの」の中身> [「やらないこと」の中身] : 直前に setup を呼ぶ
  printf '# t\n\n### 目的\n\nx\n\n### 作るもの・変更するもの\n\n%s\n\n### 完了の条件\n\nx\n\n### やらないこと\n\n%s\n' "$3" "${4:-}" | followup 1.md
  create_pr t
  check "$1" "0/1/$2" "$status/$created/$(log_has "$label_guide")/$(log_has "$local_guide")"
}
merge_script=.github/scripts/pr-impact/merge-small-prs.sh
setup guide-local; guide "変更させないファイルを直す: 手元の Claude Code に頼む" なし/あり "- \`docs/TODO.md\` と \`$merge_script\`（変更）: \`$merge_script\` のコメント"
check "当てはまったパスだけを、1回ずつ理由に書く" あり "$(log_has "変更させないファイル（\`$merge_script\`）があるため")"
setup guide-two; guide "変更させないファイルが2つ: 手元の Claude Code に頼む" なし/あり "- \`$merge_script\`
- \`.github/workflows/ci.yml\`"
check "当てはまったパスをすべて理由に書く" あり "$(log_has "変更させないファイル（\`$merge_script\`、\`.github/workflows/ci.yml\`）があるため")"
setup guide-label; guide "変更させないファイルがない: ラベルを付ける" あり/なし "- \`docs/TODO.md\`（変更）"
setup guide-out; guide "「やらないこと」だけに書かれている: ラベルを付ける" あり/なし "- \`docs/TODO.md\`（変更）" "- \`$merge_script\` の変更"
setup guide-error; echo 'echo .github/workflows/ci.yml; exit 2' > .github/scripts/config-files/filter-config-files.sh
guide "調べる処理が失敗: Issue を作り、ラベルを付ける" あり/なし "- \`$merge_script\`（変更）"
check "調べる処理が失敗: 実行ログで知らせ、知らせる文には混ぜない" "1/なし" "$(grep -c '^::warning::1.md' "$dir/out")/$(log_has '::warning::')"

echo "--- 状態のラベル"
set_status() { # set_status <今のラベル（JSON）> <set-status.sh の引数...> : gh issue edit に渡した引数を出す
  local labels="$1"
  shift
  LOG="$dir/log"
  : > "$LOG"
  LOG="$LOG" ISSUE_LABELS="$labels" PATH="$work/bin:$PATH" bash "$root/.github/scripts/ai-implement/set-status.sh" "$@"
  sed -n 's/^>>> gh issue edit 9 //p' "$LOG"
}
check "前の状態だけを外し、ほかのラベルには触らない" "--add-label Issue_Workflows実行中 --remove-label Issue_作成中 --remove-label Issue_Workflows実行依頼" "$(set_status '["Issue_作成中","bug","Issue_Workflows実行依頼"]' Issue_Workflows実行中)"
check "ラベルがなくても付ける" "--add-label Issue_確認待ち" "$(set_status '[]' Issue_確認待ち)"
check "同じ状態なら外さない" "--add-label Issue_確認待ち" "$(set_status '["Issue_確認待ち"]' Issue_確認待ち)"
check "--if-none: 状態がなければ付ける" "--add-label Issue_作成中" "$(set_status '["bug"]' --if-none Issue_作成中)"
check "--if-none: 状態があれば何もしない" "" "$(set_status '["Issue_Workflows実行中"]' --if-none Issue_作成中)"

echo "--- 始めてよいかの確認"
confirm() { # confirm <説明> <期待する go> <開いている PR（JSON）> <Issue の記録（JSON）> [きっかけ]
  : > "$dir/log"; : > "$dir/confirm-output"
  echo "$3" > "$dir/prs.json"; echo "$4" > "$dir/events.json"
  echo '{"issue":{"updated_at":"2026-01-01T00:00:10Z"}}' > "$dir/event.json"
  LOG="$dir/log" PRS="$dir/prs.json" EVENTS="$dir/events.json" ISSUE_LABELS='["Issue_Workflows実行依頼"]' GH_REPO=o/r \
    GITHUB_ACTOR="${ACTOR:-tester}" START_LABEL=Issue_Workflows実行依頼 WAIT_SECONDS=0 GITHUB_OUTPUT="$dir/confirm-output" GITHUB_EVENT_NAME="${5:-issues}" GITHUB_EVENT_PATH="$dir/event.json" \
    PATH="$work/bin:$PATH" bash "$root/.github/scripts/ai-implement/confirm-start.sh" > /dev/null 2>&1
  check "$1" "0/go=$2" "$?/$(cat "$dir/confirm-output")"
  LOG="$dir/log"
}
removed() { echo "[{\"event\":\"unlabeled\",\"label\":{\"name\":\"$1\"},\"actor\":{\"type\":\"$2\"},\"created_at\":\"2026-01-01T00:00:$3Z\"}]"; }
pr() { echo "[{\"headRefName\":\"$1\",\"isCrossRepository\":$2,\"url\":\"https://example.com/pull/5\"}]"; }
confirm "PR も取り消しもなければ始める" true "[]" "[]"
confirm "待つ間に人間がラベルを外したら始めない" false "[]" "$(removed Issue_Workflows実行依頼 User 30)"
check "取り消したときは、コメントもラベルの変更もしない" "" "$(cat "$dir/log")"
confirm "付ける前に外した記録は数えない" true "[]" "$(removed Issue_Workflows実行依頼 User 05)"
confirm "bot が外した記録は数えない" true "[]" "$(removed Issue_Workflows実行依頼 Bot 30)"
confirm "ほかのラベルを外しても始める" true "[]" "$(removed Issue_確認待ち User 30)"
confirm "記録が複数ページでも数える" false "[]" "$(echo "[]"; removed Issue_Workflows実行依頼 User 30)"
confirm "この Issue の PR が開いていれば始めない" false "$(pr ai/issue-9-3 false)" "[]"
check "PR が開いていることを知らせ、状態を戻す" "あり/あり" "$(log_has https://example.com/pull/5)/$(log_has '--add-label Issue_PR作成済み --remove-label Issue_Workflows実行依頼')"
confirm "番号の先頭だけが同じ Issue の PR は関係ない" true "$(pr ai/issue-91-3 false)" "[]"
confirm "fork の PR は関係ない" true "$(pr ai/issue-9-3 true)" "[]"
confirm "手動の実行では取り消しを調べない" true "[]" "$(removed Issue_Workflows実行依頼 User 30)" workflow_dispatch

daily() { # daily <説明> <期待> <Issue を変える項目（jq の式）> : GitHub Actions が始めた実行
  : > "$dir/confirm-output"
  DAILY_ISSUE=$(jq -n '{author: {login: "app/github-actions"}, state: "OPEN", labels: [{name: "Issue_毎日の改善"}]}' | jq "$3") \
    LOG="$dir/log" PRS=<(echo '[]') GH_REPO=o/r GITHUB_ACTOR="github-actions[bot]" START_LABEL=x WAIT_SECONDS=0 GITHUB_OUTPUT="$dir/confirm-output" \
    GITHUB_EVENT_NAME=workflow_dispatch PATH="$work/bin:$PATH" bash "$root/.github/scripts/ai-implement/confirm-start.sh" > /dev/null 2>&1
  check "$1" "$2" "$?/$(cat "$dir/confirm-output")"
}
daily "毎日の改善の Issue なら、人間のラベルなしで始める" "0/go=true" .
daily "毎日の改善でも、人間が作った Issue は始めない" "1/go=false" '.author.login = "tester"'
daily "毎日の改善のラベルがなければ始めない" "1/go=false" '.labels = [{name: "Issue_確認待ち"}]'
daily "閉じた Issue は始めない" "1/go=false" '.state = "CLOSED"'
workflow="$root/.github/workflows/ai-implement.yml"
check "bot が始めた実行でも、Claude を auto mode で動かす" "1/1" "$(grep -cE '^ +allowed_bots: github-actions$' "$workflow")/$(grep -cE '^ +--permission-mode auto$' "$workflow")"

echo "--- 公開する前の検査"
setup token; change_docs; echo "$fake_token" | followup 1.md; create_pr t
check "中身にトークンの形" "1/" "$status/$(cat "$LOG")"
setup name; change_docs; echo x | followup "$fake_token.md"; create_pr t
check "ファイル名にトークンの形" "1/" "$status/$(cat "$LOG")"
setup unreadable; change_docs; echo x | followup 1.md; chmod 000 "$handoff/followups/1.md"; create_pr t
check "読み取れないファイル" "1/" "$status/$(cat "$LOG")"

echo "--- 回答欄"
read_issue() { # read_issue <本文のファイル>
  ISSUE_BODY="$1" RUNNER_TEMP="$dir/tmp" GITHUB_OUTPUT="$dir/output" GITHUB_EVENT_NAME=workflow_dispatch PATH="$work/bin:$PATH" bash "$root/.github/scripts/ai-implement/read-issue.sh" > /dev/null 2>&1
  echo $?
}
answer() { # answer <説明> : 直前に作った Issue の本文で、未回答なら止まり、回答すれば進むことを確かめる
  awk '/^>>> gh issue create/ { found=1; next } /^>>> / { found=0 } found' "$LOG" > "$dir/body.md"
  check "$1: 未回答なら止まる" 1 "$(read_issue "$dir/body.md")"
  sed '0,/^- \[ \]/s//- [x]/' "$dir/body.md" > "$dir/checked.md"
  check "$1: チェックがあれば進む" 0 "$(read_issue "$dir/checked.md")"
  sed '0,/^補足:/s//補足: 条件/' "$dir/body.md" > "$dir/note.md"
  check "$1: 補足があれば進む" 0 "$(read_issue "$dir/note.md")"
  sed 's/$/\r/' "$dir/body.md" > "$dir/crlf.md"
  check "$1: GitHub の画面で編集した本文（CRLF）でも止まる" 1 "$(read_issue "$dir/crlf.md")"
}
setup form; followup 1.md < .github/followup-issue.md; create_pr t; answer "ひな形どおり"
setup crlf; sed 's/$/\r/' .github/followup-issue.md | followup 1.md; create_pr t; answer "AI が CRLF で書いた"
setup space; sed 's/^### .*/&  /' .github/followup-issue.md | followup 1.md; create_pr t; answer "見出しの末尾に空白"
setup short; sed '/^### 目的/,$d' .github/followup-issue.md | followup 1.md; create_pr t; answer "「補足:」で終わる"
setup missing; printf '# t\n\n### 目的\nx\n' | followup 1.md; create_pr t; answer "回答欄を書き忘れた"
printf '### 目的\nx\n' > "$dir/plain.md"
check "回答欄のない普通の Issue は進む" 0 "$(read_issue "$dir/plain.md")"

setup event
printf '書き換え後\n' > "$dir/edited.md"
read_event() { # read_event <ラベルを付けた時点の本文> : 今の本文は「書き換え後」
  jq -n --arg body "$1" '{issue: {title: "付けた時点の題", body: $body}}' > "$dir/event.json"
  rm -f .ai/review/issue.md
  ISSUE_BODY="$dir/edited.md" RUNNER_TEMP="$dir/tmp" GITHUB_OUTPUT="$dir/output" GITHUB_EVENT_NAME=issues GITHUB_EVENT_PATH="$dir/event.json" \
    PATH="$work/bin:$PATH" bash "$root/.github/scripts/ai-implement/read-issue.sh" > /dev/null 2>&1
  echo $?
}
check "ラベルで始まったとき: 進む" 0 "$(read_event 確かめた本文)"
check "ラベルで始まったとき: 付けた時点の内容を使い、後の書き換えは使わない" "# 付けた時点の題  確かめた本文" "$(tr '\n' ' ' < .ai/review/issue.md | sed 's/ *$//')"
check "ラベルで始まったとき: 回答欄が空なら止まる" 1 "$(read_event "$(cat .github/followup-issue.md)")"

echo "--- 成果物を保存する前の検査（claude-output/check-handoff.sh）"
scan() { # scan <期待> <説明> [出るべき文] : setup の後に呼ぶ
  RUNNER_TEMP="$dir/tmp" CLAUDE_TOKEN="$claude_token" JOB_TOKEN="$job_token" bash "$root/.github/scripts/claude-output/check-handoff.sh" > "$dir/out" 2>&1
  scan_status=$?
  check "$2" "$1" "$scan_status"
  if [ -n "${3:-}" ]; then check "$2: 止まった理由" 0 "$(grep -qF -- "$3" "$dir/out"; echo $?)"; fi
}
setup s1; echo hello | followup 1.md; scan 0 "問題のない成果物は通す"
setup s2; echo "$claude_token" | followup 1.md; scan 1 "トークンの実値" "トークンが含まれている"
setup s3; printf "$claude_token" | base64 | followup 1.md; scan 1 "base64 にしたトークン" "トークンが含まれている"
setup s4; echo "$fake_key" | followup 1.md; scan 1 "秘密鍵の形" "ような文字列"
setup s5; echo x | followup "$claude_token.md"; scan 1 "ファイル名にトークンの実値" "トークンが含まれている"
setup s6; echo x | followup 1.md; ln -s /etc/hostname "$handoff/followups/2.md"; scan 1 "シンボリックリンク" "通常のファイルではない"
setup s7; { printf '\0\1'; echo "$fake_token"; } > a.bin; git add a.bin; scan 1 "バイナリファイルの中のトークンの形" "ような文字列"
setup s8; echo x | followup 1.md; chmod 000 "$handoff/followups/1.md"; scan 1 "読み取れないファイル" "調べられない"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
