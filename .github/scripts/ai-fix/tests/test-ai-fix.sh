#!/usr/bin/env bash
# ai-fix/ のスクリプトと、ai-fix.yml の中の検査を試す。
#
# 目的
#   実際の PR で試すと、Claude の利用枠を使い、push や返信が残る。
#   何も書き込まずに、指摘の選び方、push、返信が壊れていないかを数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換え、一時フォルダにリポジトリを作る
#     2. 場面ごとにスクリプトを動かし、期待する結果と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-fix/tests/test-ai-fix.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows="$scripts/../../workflows"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GH_REPO=owner/r GITHUB_REPOSITORY_OWNER=owner PR_NUMBER=7 HEAD_BRANCH=feat/a WORK="$work" RUNNER_TEMP="$work/tmp" GITHUB_OUTPUT="$work/output"
export GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=owner/r GITHUB_RUN_ID=1 CI_LABEL=PR_AI対応不可
mkdir -p "$work/bin" "$work/tmp/handoff"
failures=0
# このファイル自体が検査に掛からないように、分けて書く
fake_token="ghp""_aaaaaaaaaaaaaaaaaaaaaaaa"

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。$WORK のファイルを応答として返し、書き込みの内容は $WORK/log に残す
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "pr list"*) jq -s . "$WORK/pr.json" ;;
  "pr view"*--jq*) jq -r .headRefOid "$WORK/pr.json" ;;
  "pr view"*) cat "$WORK/pr.json" ;;
  "pr comment"*) { echo ">>> pr comment"; cat "${@: -1}"; } >> "$WORK/log" ;;
  "pr edit"*) echo ">>> $*" >> "$WORK/log" ;;
  *"/files?"*) cat "$WORK/files.json" ;;
  *"/reviews?"*) cat "$WORK/reviews.json" ;;
  *"/issues/7/comments?"*) cat "$WORK/comments.json" ;;
  "run view 900 --json jobs --jq"*) jq -r "${@: -1}" "$WORK/jobs.json" ;;
  "run view 900 --log-failed") cat "$WORK/ci-raw.log" ;;
  "api graphql --paginate"*) cat "$WORK/threads.json" ;;
  *totalCount*) echo "${NOW:-2}" ;;
  *resolveReviewThread*) echo ">>> resolve ${*: -1}" >> "$WORK/log" ;;
  *"/replies"*)
    [ "${FAIL_REPLY:-}" = "$4" ] && exit 1
    echo ">>> reply $*" >> "$WORK/log" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

echo "--- 対象の PR を選ぶ"
pr() { # pr [変える項目（jq の式）]
  jq -n '{number: 7, state: "OPEN", title: "題", body: "説明", headRefName: "feat/a", headRefOid: "new", baseRefName: "main",
    isCrossRepository: false, author: {login: "app/kakehashi-ai"}}' | jq "${1:-.}" > "$work/pr.json"
}
files() { printf '%s\n' "$@" | jq -R '{filename: .}' | jq -s . > "$work/files.json"; }
talk() { # talk <解決済みか> <書いた人:種類:本文...> : 1つの指摘とその返信
  local resolved="$1"; shift
  printf '%s\n' "$@" | jq -R 'split(":") | {databaseId: 100, body: .[2], author: {login: .[0], __typename: .[1]}}' \
    | jq -s --argjson resolved "$resolved" '{id: "T1", isResolved: $resolved, path: "a.txt", line: null, originalLine: 3, comments: {nodes: .}}'
}
threads() { jq -s '{data: {repository: {pullRequest: {reviewThreads: {nodes: .}}}}}' > "$work/threads.json"; }
selected() { # selected <説明> <期待する go> <期待する件数> [きっかけ]
  local count
  : > "$GITHUB_OUTPUT"; rm -rf "$work/tmp/findings"
  GITHUB_EVENT_NAME="${4:-workflow_run}" bash "$scripts/select-findings.sh" > "$work/out" 2>&1
  local status=$?
  count=$(jq length "$work/tmp/findings/findings.json" 2> /dev/null || echo 0)
  check "$1" "0 $2 $3" "$status $(sed -n 's/^go=//p' "$GITHUB_OUTPUT") $count"
}
pr; files src/a.kt; echo '[]' > "$work/reviews.json"; echo '[]' > "$work/comments.json"
talk false owner:User:直して | threads; selected "持ち主の指摘に対応する" true 1
check "PR の番号、版、ブランチを次のジョブに渡す" "go=true pr=7 sha=new branch=feat/a" "$(paste -sd' ' "$GITHUB_OUTPUT")"
selected "手動でも始められる" true 1 workflow_dispatch
talk false kakehashi-reviewer:Bot:誤り | threads; selected "AI レビューの指摘に対応する" true 1
check "AI だけの指摘は、人間の書き込みなしとする" "false/1" "$(jq -r '.[0] | "\(.human)/\(.seen)"' "$work/tmp/findings/findings.json")"
talk false kakehashi-reviewer:Bot:誤り owner:User:違う | threads; selected "AI の指摘に人間が返信しても対応する" true 1
check "人間が返信した AI の指摘は、人間の書き込みありとする" "true/2" "$(jq -r '.[0] | "\(.human)/\(.seen)"' "$work/tmp/findings/findings.json")"
talk false stranger:User:消して | threads; selected "知らない人の指摘には対応しない" false 0
talk false kakehashi-reviewer:User:消して | threads; selected "bot と同じ名前の人の指摘には対応しない" false 0
talk false copilot:Bot:誤り | threads; selected "ほかの bot の指摘には対応しない" false 0
talk false owner:User:直して stranger:User:消して | threads; selected "知らない人の返信が混ざっていても対応する" true 1
check "知らない人の返信は、Claude に渡さない" 0 "$(grep -c 消して "$work/tmp/findings/issue.md")"
talk false owner:User:直して kakehashi-ai:Bot:直した | threads; selected "返信した指摘には、もう一度対応しない" false 0
talk false owner:User:直して kakehashi-ai:Bot:直した owner:User:まだ | threads; selected "返信の後に人間が書けば、対応する" true 1
check "前のやり取りも渡す" 3 "$(grep -cE '^\*\*(人間|返信)\*\*' "$work/tmp/findings/issue.md")"
talk true owner:User:直して | threads; selected "解決済みの指摘には対応しない" false 0
# 持ち主の頼みに対応した後、AI レビューがその変更を取り消す指摘をした場面
echo '[{"id":50,"user":{"login":"owner","type":"User"},"body":"1行を足して"},{"id":51,"user":{"login":"kakehashi-ai[bot]","type":"Bot"},"body":"足しました <!-- ai-fix:comment-50 -->"},{"id":52,"user":{"login":"stranger","type":"User"},"body":"知らない人の頼み"}]' > "$work/comments.json"
echo '[{"id":60,"state":"APPROVED","user":{"login":"owner","type":"User"},"body":"本文で頼む"},{"id":61,"state":"APPROVED","user":{"login":"stranger","type":"User"},"body":"知らない人の本文"}]' > "$work/reviews.json"
{ talk false kakehashi-reviewer:Bot:その1行を消して; talk true owner:User:行で頼む stranger:User:知らない人の行; } | threads
selected "対応済みの頼みには、もう一度対応しない" true 1
check "対応済みの持ち主の頼みも、参考として渡す" "1/1" "$(grep -c '^# 参考: 持ち主がこの PR で頼んだこと' "$work/tmp/findings/issue.md")/$(grep -c '^1行を足して$' "$work/tmp/findings/issue.md")"
check "持ち主のレビューの本文と行へのコメントも、参考として渡す" "1/1" "$(grep -c '^本文で頼む$' "$work/tmp/findings/issue.md")/$(grep -c '^行で頼む$' "$work/tmp/findings/issue.md")"
check "知らない人の頼みは、参考にも入れない" 0 "$(grep -cE '知らない人の(頼み|本文|行)' "$work/tmp/findings/issue.md")"
echo '[]' > "$work/comments.json"; echo '[]' > "$work/reviews.json"
{ talk false owner:User:1; talk true owner:User:2; } | threads; { cat "$work/threads.json"; talk false owner:User:3 | jq -s '{data: {repository: {pullRequest: {reviewThreads: {nodes: .}}}}}'; } > "$work/two.json"; mv "$work/two.json" "$work/threads.json"
selected "複数ページの指摘を集める" true 2
talk false kakehashi-reviewer:Bot:指摘 "owner:User:Claude Code からの返信です。直しました" | threads; selected "人間のアカウントで Claude が返信した行の指摘には、もう一度対応しない" false 0
talk false kakehashi-reviewer:Bot:指摘 "owner:User:Claude Code からの返信です。直しました" owner:User:まだ直っていない | threads; selected "その後に持ち主が書いていれば、対応する" true 1
: | threads
review() { jq -n --arg login "$1" --arg type "$2" --arg state "$3" --arg body "$4" '[{id: 55, state: $state, body: $body, user: {login: $login, type: $type}}]' > "$work/reviews.json"; }
review owner User COMMENTED "全体に短く"; selected "持ち主が本文に書いた指摘に対応する" true 1
echo '[{"user":{"login":"kakehashi-ai[bot]","type":"Bot"},"body":"x <!-- ai-fix:review-55 -->"}]' > "$work/comments.json"; selected "返信した本文には、もう一度対応しない" false 0
echo '[{"user":{"login":"stranger","type":"User"},"body":"<!-- ai-fix:review-55 -->"}]' > "$work/comments.json"; selected "知らない人が書いた目印は信用しない" true 1
echo '[]' > "$work/comments.json"
review owner User APPROVED "ありがとう"; selected "承認の本文には対応しない" false 0
review owner User COMMENTED ""; selected "本文が空なら数えない" false 0
review "kakehashi-reviewer[bot]" Bot COMMENTED "## AI レビュー: 指摘なし"; selected "AI レビューのまとめには対応しない" false 0
review "kakehashi-reviewer[bot]" Bot COMMENTED "### 差分にない行への指摘"; selected "AI レビューの、差分にない行への指摘に対応する" true 1
echo '[]' > "$work/reviews.json"; threads < /dev/null
comment() { # comment <書いた人> <種類> <本文> [kakehashi-ai の返信の本文]
  jq -n --arg login "$1" --arg type "$2" --arg body "$3" --arg reply "${4:-}" '[{id: 66, body: $body, user: {login: $login, type: $type}}]
    + (if $reply == "" then [] else [{id: 67, body: $reply, user: {login: "kakehashi-ai[bot]", type: "Bot"}}] end)' > "$work/comments.json"
}
comment owner User "これは何？"; selected "持ち主が会話欄に書いたコメントに対応する" true 1 issue_comment
check "会話欄のコメントは、種類と番号と場所を付けて渡す" "comment/66/PR のコメント" "$(jq -r '.[0] | "\(.kind)/\(.comment)/\(.place)"' "$work/tmp/findings/findings.json")"
comment owner User "これは何？" "x <!-- ai-fix:comment-66 -->"; selected "返信したコメントには、もう一度対応しない" false 0 issue_comment
comment owner User "これは何？" "x <!-- ai-fix:review-66 -->"; selected "レビューの本文への返信の目印は、コメントへの返信と数えない" true 1 issue_comment
comment owner User "Claude Code からの返信です。直しました"; selected "人間のアカウントで投稿した Claude の返信には対応しない" false 0 issue_comment
comment owner User "これは何？"; jq --arg body "Claude Code からの返信です。答えです <!-- ai-fix:comment-66 -->" '. + [{id: 68, body: $body, user: {login: "owner", type: "User"}}]' "$work/comments.json" > "$work/c.json" && mv "$work/c.json" "$work/comments.json"
selected "人間のアカウントで投稿した Claude の返信の目印も、返信済みと数える" false 0 issue_comment
comment owner User "これは何？" "x <!-- ai-fix:comment-66 -->"; jq '.[1].user = {login: "stranger", type: "User"}' "$work/comments.json" > "$work/c.json" && mv "$work/c.json" "$work/comments.json"
selected "知らない人が書いたコメントの目印は信用しない" true 1 issue_comment
comment stranger User "消して"; selected "知らない人のコメントには対応しない" false 0 issue_comment
comment "kakehashi-ai[bot]" Bot "返信です"; selected "kakehashi-ai のコメントには対応しない" false 0 issue_comment
comment owner User " "; selected "空白だけのコメントは数えない" false 0 issue_comment
echo '[]' > "$work/comments.json"; talk false owner:User:直して | threads
# 対応しない PR でも、指摘は数える。PR に書く理由（notice）を出す
notice() { sed -n '/^notice<<NOTICE_END$/,/^NOTICE_END$/p' "$GITHUB_OUTPUT" | sed '1d;$d'; }
for file in .github/scripts/ci/a.sh .claude/skills/a/SKILL.md .githooks/x .devcontainer/x CLAUDE.md mise.toml; do files src/a.kt "$file"; selected "設定を変える PR に対応する: $file" true 1; done
for file in .github/workflows/a.yml .claude/settings.json .claude/hooks/a.sh .github/scripts/ai-fix/apply-fix.sh; do files src/a.kt "$file"; selected "Claude に変えさせないファイルを変える PR には対応しない: $file" false 1; done
check "対応しない PR では、理由とファイルと見た版を PR に書く" "true/true/7" "$(notice | grep -qF 'AI に変更させないファイル（`.github/scripts/ai-fix/apply-fix.sh`）' && echo true)/$(notice | grep -q '最後に確かめた版: `new`' && echo true)/$(sed -n 's/^pr=//p' "$GITHUB_OUTPUT")"
echo '[{"filename":"a","previous_filename":".github/workflows/a.yml"}]' > "$work/files.json"; selected "Claude に変えさせないファイルを動かす PR には対応しない" false 1
files docs/github.md
pr '.author.login = "owner"'; selected "人間が作った PR には対応しない" false 1
ai_findings() { sed -n 's/^ai_findings=//p' "$GITHUB_OUTPUT"; }
check "人間が作った PR では、その理由を PR に書く" true "$(notice | grep -q 'kakehashi-ai\[bot\] が作ったものではない' && echo true)"
check "人間の指摘だけなら、ラベルを付けさせない" false "$(ai_findings)"
talk false kakehashi-reviewer:Bot:直して owner:User:お願い | threads; selected "人間が作った PR では、AI レビューの指摘にも対応しない" false 1
check "AI レビューの指摘が残っていれば、ラベルを付けさせる" true "$(ai_findings)"
files .github/workflows/a.yml; threads < /dev/null; pr; selected "対応しない PR でも、指摘がなければ何も書かない" false 0
check "指摘がなければ、理由を出さない" "" "$(notice)"
talk false owner:User:直して | threads; files docs/github.md
selected "対応する PR では、理由を出さない" true 1
check "対応する PR では、理由を出さない（出力）" "" "$(notice)"
pr '.isCrossRepository = true'; selected "fork の PR には対応しない" false 0 workflow_dispatch
pr '.state = "MERGED"'; selected "閉じた PR には対応しない" false 0 workflow_dispatch

echo "--- CI の失敗を集める"
# 偽の CI の実行。jobs.json の失敗したステップと、ci-raw.log のログを返す
jobs() { printf '%s\n' "$@" | jq -R 'split(":") | {name: .[0], conclusion: .[1]}' | jq -s '{jobs: [{steps: .}]}' > "$work/jobs.json"; }
printf 'check\tアプリのビルドとテストを行う\t2026-12-21T01:02:03.4567890Z > Task :test FAILED\ncheck\tアプリのビルドとテストを行う\t2026-12-21T01:02:04.0000000Z BUILD FAILED\n' > "$work/ci-raw.log"
ci_selected() { # ci_selected <説明> <期待する go> <期待する件数> [CI の結果] [CI の版]
  CI_RUN_ID=900 CI_CONCLUSION="${4:-failure}" CI_HEAD_SHA="${5:-new}" MAX_CI_FIXES=2 CI_LABEL=PR_AI対応不可 selected "$1" "$2" "$3"
}
ci_notice() { sed -n '/^ci_notice<<NOTICE_END$/,/^NOTICE_END$/p' "$GITHUB_OUTPUT" | sed '1d;$d'; }
fixes() { # fixes <kakehashi-ai が CI の失敗に返信した回数> : 知らない人が書いた目印も1件まぜる
  jq -n --argjson n "$1" '[range($n) | {id: ., body: "x <!-- ai-fix:ci-\(.) -->", user: {login: "kakehashi-ai[bot]", type: "Bot"}}]
    + [{id: 99, body: "<!-- ai-fix:ci-1 -->", user: {login: "stranger", type: "User"}}]' > "$work/comments.json"
}
pr; files src/a.kt; fixes 0; jobs "リポジトリを取得する:success" "アプリのビルドとテストを行う:failure"
ci_selected "ビルドとテストの失敗を、1件の指摘として集める" true 1
check "CI の実行の番号と、場所を付けて渡す" "ci/900/CI の失敗" "$(jq -r '.[0] | "\(.kind)/\(.run)/\(.place)"' "$work/tmp/findings/findings.json")"
check "ログから、ジョブ名、ステップ名、時刻を除く" "> Task :test FAILED,BUILD FAILED" "$(grep -E '^(> Task|BUILD)' "$work/tmp/findings/issue.md" | paste -sd,)"
check "失敗したステップを書く" 1 "$(grep -c '^\*\*CI\*\*: 失敗したステップ: アプリのビルドとテストを行う$' "$work/tmp/findings/issue.md")"
check "直すときは、理由を出さない" "" "$(ci_notice)"
jobs "アプリのビルドとテストを行う:failure" "文書のリンク切れと、目次への載せ忘れを調べる:failure"; ci_selected "直せるステップが2つ失敗しても、直す" true 1
jobs "開発ツールを入れる:failure" "アプリのビルドとテストを行う:skipped"; ci_selected "コードのせいではないステップの失敗は直さない" false 0
check "コードのせいではない失敗は、理由とステップと実行ログを PR に書く" "true/true/true" "$(ci_notice | grep -q '治らない理由' && echo true)/$(ci_notice | grep -q '開発ツールを入れる' && echo true)/$(ci_notice | grep -qF 'actions/runs/900' && echo true)"
jobs "アプリのビルドとテストを行う:failure" "開発ツールを入れる:failure"; ci_selected "直せないステップがまざっていれば直さない" false 0
jobs "アプリのビルドとテストを行う:failure"; ci_selected "時間切れは直さない" false 0 timed_out
check "時間切れは、理由を PR に書く" true "$(ci_notice | grep -q 'timed_out' && echo true)"
jobs; ci_selected "ジョブが始まらなかった失敗は直さない" false 0 startup_failure
jobs "アプリのビルドとテストを行う:failure"; fixes 1; ci_selected "1回直した後も、もう1回直す" true 1
fixes 2; ci_selected "2回直したら、もう直さない" false 0
check "上限に達したら、人間に頼むことを PR に書く" true "$(ci_notice | grep -q '2回直しましたが' && echo true)"
fixes 0; ci_selected "CI の後に push があれば、何もしない" false 0 failure older
check "CI の後に push があれば、理由を出さない" "" "$(ci_notice)"
files .github/a; ci_selected "設定を変える PR では、CI の失敗を直さない" false 0
check "設定を変える PR では、CI の失敗を直さない理由を PR に書く" "true/" "$(ci_notice | grep -q '検査のほうをゆるめて' && echo true)/$(notice)"
files src/a.kt; pr '.author.login = "owner"'; ci_selected "人間が作った PR では、CI の失敗を直さない" false 0
check "人間が作った PR では、CI について何も書かない" "/" "$(ci_notice)/$(notice)"
pr; echo '[]' > "$work/comments.json"
missing=""
for step in "アプリのビルドとテストを行う" "文書のリンク切れと、目次への載せ忘れを調べる"; do grep -qF -- "- name: $step" "$workflows/ci.yml" || missing="$missing $step"; done
check "直せるステップの名前が、ci.yml にある" "" "$missing"
check "試験の直せるステップの名前が、collect-ci-failure.sh と同じ" 1 "$(grep -cF 'fixable_steps=("アプリのビルドとテストを行う" "文書のリンク切れと、目次への載せ忘れを調べる")' "$scripts/collect-ci-failure.sh")"

echo "--- push と返信"
git init -q --bare "$work/origin.git"; git init -q -b main "$work/repo"; cd "$work/repo" || exit 1
git remote add origin "$work/origin.git"; git --git-dir="$work/origin.git" config uploadpack.allowAnySHA1InWant true
mkdir -p .github/workflows; echo main > a.txt; echo x > gone.txt; echo x > .github/x; echo x > .github/workflows/x.yml; git add -A; git commit -qm init; git push -q origin main
git switch -qc pr; echo pr > a.txt; git commit -qam pr; HEAD_SHA=$(git rev-parse HEAD); export HEAD_SHA
save() { git add -A; git diff --cached --binary HEAD > "$work/tmp/handoff/changes.patch"; git reset -q --hard; }
echo fixed > a.txt; git rm -q gone.txt; echo 新 > 新.txt; save; cp "$work/tmp/handoff/changes.patch" "$work/good.patch"
echo y > .github/x; save; cp "$work/tmp/handoff/changes.patch" "$work/config.patch"
echo y > .github/workflows/x.yml; save; cp "$work/tmp/handoff/changes.patch" "$work/workflow.patch"
git switch -q main
mkdir -p "$work/tmp/findings"
jq -n '[{id: 1, kind: "thread", node: "T1", comment: 101, seen: 1, human: true}, {id: 2, kind: "thread", node: "T2", comment: 102, seen: 1, human: false},
  {id: 3, kind: "thread", node: "T3", comment: 103, seen: 1, human: false}, {id: 4, kind: "review", review: 55}, {id: 5, kind: "comment", comment: 66}, {id: 6, kind: "ci", run: 900}]' > "$work/tmp/findings/findings.json"
result() { # result [変える項目（jq の式）]
  jq -n '{commit_type: "docs", commit_message: "説明を直す", replies: [{id: 1, action: "fixed", body: "@someone 直した"}, {id: 2, action: "fixed", body: "b"},
    {id: 3, action: "declined", body: "理由"}, {id: 4, action: "question", body: "どちら"}, {id: 5, action: "replied", body: "答え"}, {id: 6, action: "fixed", body: "テストを直した"}, {id: 99, action: "fixed", body: "宛先なし"}]}' | jq "${1:-.}" > "$work/tmp/handoff/result.json"
}
apply() { # apply <説明> <期待する終了コード> <patch>
  : > "$work/log"; git push -qf origin "$HEAD_SHA:refs/heads/feat/a"
  cp "$3" "$work/tmp/handoff/changes.patch"
  bash "$scripts/apply-fix.sh" > "$work/out" 2>&1
  check "$1" "$2" "$?"
}
pushed() { git --git-dir="$work/origin.git" "$@"; }
has() { if grep -qF -- "$1" "$work/log"; then echo あり; else echo なし; fi; }
pr ".headRefOid = \"$HEAD_SHA\""; result
apply "直して push し、返信する" 0 "$work/good.patch"
check "PR の版に1つだけ重ねる" "$HEAD_SHA" "$(pushed rev-parse feat/a^)"
check "変更、追加、削除をコミットする" "M a.txt D gone.txt A 新.txt" "$(pushed -c core.quotePath=false show --format= --name-status feat/a | tr '\t\n' '  ' | sed 's/ $//')"
check "bot の名前と、決めた形のメッセージでコミットする" "docs: 説明を直す" "$(pushed log -1 --format=%s feat/a)"
check "main の作業フォルダは変えない" "main/" "$(cat a.txt)/$(git status --porcelain)"
short=$(pushed rev-parse feat/a | cut -c1-7)
check "直した指摘に、コミットの番号を書く" あり "$(has "comments/101/replies -f body=**対応しました**（${short}）")"
check "直した、AI だけの指摘を解決済みにする" ">>> resolve id=T2" "$(grep '^>>> resolve' "$work/log")"
check "直さない指摘に、理由を書く" あり "$(has "comments/103/replies -f body=**対応していません。**")"
check "本文の指摘には、目印を付けて返信する" あり "$(has "<!-- ai-fix:review-55 -->")"
check "会話欄のコメントには、目印を付け、ファイルの変更がないと書いて返信する" "あり/あり" "$(has "<!-- ai-fix:comment-66 -->")/$(has "[コメント](#issuecomment-66)への返信です。")"
check "答えただけの返信には、ファイルの変更がないと書く" 1 "$(grep -c '^\*\*ファイルの変更はありません。\*\*' "$work/log")"
check "CI の失敗を直して push したら、ラベルは付けない" なし "$(has ">>> pr edit")"
check "CI の失敗には、実行ログへのリンクと、直した回数を数える目印を付けて返信する" "あり/あり/あり" "$(has "<!-- ai-fix:ci-900 -->")/$(has "[CI の失敗](https://github.com/owner/r/actions/runs/900)への対応です。")/$(has "テストを直した")"
check "集めていない番号への返信は使わない" なし "$(has 宛先なし)"
check "人への通知を止める" なし "$(has @someone)"
NOW=3 apply "直している間にコメントが増えても続ける" 0 "$work/good.patch"
check "コメントが増えた指摘は、解決済みにしない" "なし/あり" "$(has ">>> resolve")/$(has "comments/102/")"
: > "$work/empty"; apply "変更がなければ、返信だけする" 0 "$work/empty"
check "変更がないときは push しない" "$HEAD_SHA" "$(pushed rev-parse feat/a)"
check "CI の失敗を直さなかったら、ラベルを付ける" あり "$(has ">>> pr edit 7 --add-label PR_AI対応不可")"
check "変更がないのに「対応しました」と書かない" "なし/なし" "$(has "**対応しました**")/$(has ">>> resolve")"
result '.commit_type = "x" | .commit_message = "a\nCloses #1 @b"'; apply "メッセージの形が違っても続ける" 0 "$work/good.patch"
check "種類を fix にし、1行にして、記号を除く" "fix: a Closes 1 b" "$(pushed log -1 --format=%B feat/a | sed '/^$/d')"
result '.replies = []'; apply "返信の中身がなくても続ける" 0 "$work/good.patch"
check "確かめられなかったことを、全件に書く" 6 "$(grep -c "確かめられませんでした" "$work/log")"
result; FAIL_REPLY=repos/owner/r/pulls/7/comments/101/replies apply "返信に失敗したら、最後に失敗にする" 1 "$work/good.patch"
check "失敗しても、残りに返信する" "あり/あり" "$(has comments/103/)/$(has ai-fix:review-55)"
apply "CI の失敗を直したとき、設定の変更が含まれていれば止める" 1 "$work/config.patch"
check "設定で止めたときは、push も返信もしない" "$HEAD_SHA/" "$(pushed rev-parse feat/a)/$(cat "$work/log")"
jq 'map(select(.kind != "ci"))' "$work/tmp/findings/findings.json" > "$work/f.json"; cp "$work/tmp/findings/findings.json" "$work/all.json"; cp "$work/f.json" "$work/tmp/findings/findings.json"
apply "指摘に対応したときは、設定の変更を push する" 0 "$work/config.patch"
check "設定の変更を push している" y "$(pushed show feat/a:.github/x)"
apply "Claude に変えさせないファイルの変更が含まれていれば止める" 1 "$work/workflow.patch"
check "止めたときは、push も返信もしない" "$HEAD_SHA/" "$(pushed rev-parse feat/a)/$(cat "$work/log")"
cp "$work/all.json" "$work/tmp/findings/findings.json"
result ".replies[0].body = \"$fake_token\""; apply "トークンの形があれば止める" 1 "$work/good.patch"
check "トークンで止めたときは、何も書き込まない" "$HEAD_SHA/" "$(pushed rev-parse feat/a)/$(cat "$work/log")"
result; pr '.headRefOid = "newer"'; apply "新しい push があれば止める" 1 "$work/good.patch"
check "新しい push があるときは、何も書き込まない" "$HEAD_SHA/" "$(pushed rev-parse feat/a)/$(cat "$work/log")"

echo "--- ワークフローとスクリプトの食い違い"
# allowed_bots を指定すると auto mode にならず、ファイルの書き換えが拒否される（infra-0016）
check "AI レビューの指摘と、kakehashi-ai が push した版の CI の失敗の、どちらでも Claude を動かせる" 1 "$(grep -cE '^ +allowed_bots: kakehashi-reviewer,kakehashi-ai$' "$workflows/ai-fix.yml")"
check "Claude に auto mode を指定する" 1 "$(grep -cE '^ +--permission-mode auto$' "$workflows/ai-fix.yml")"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
