#!/usr/bin/env bash
# record-metrics/ のスクリプトと、使用量を残す4つのワークフローを試す。
#
# 目的
#   数え方が間違っていても、エラーは出ず、間違った数字をもとに AI に任せる範囲を決めてしまう。
#   PR の文章が、外部のサービスや metrics ブランチに混ざっても気づきにくい。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 指摘、質問、CI、コミットを混ぜた PR を1つ作り、数えた結果を確かめる
#     2. metrics ブランチへの記録と、Langfuse に送る内容を確かめる
#     3. 4つのワークフローから使用量と文章の手順を取り出し、同じ形になることと、文章が暗号化されることを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/record-metrics/tests/test-record-metrics.sh
#
# 前提
#   - 一時フォルダの中だけで動く。gh と curl は偽のコマンドに置き換え、GitHub にも Langfuse にも送らない
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows=$(cd "$scripts/../../workflows" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export WORK="$work" GIT_CONFIG_GLOBAL=/dev/null GH_REPO=o/r GITHUB_REPOSITORY_OWNER=owner GITHUB_OUTPUT="$work/output" RUNNER_TEMP="$work" GITHUB_RUN_ID=123 GITHUB_SHA=0123abc
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

mkdir -p "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "api graphql"*) echo "$*" > "$WORK/search"; jq -c '{data: {search: {nodes: .}}}' "$WORK/prs.json" ;;
  *"/ci.yml/runs?"*) cat "$WORK/ci.json" ;;
  *"/attempts/1 "*) echo "$*" >> "$WORK/attempts"; echo failure ;;
  *"/artifacts?name=usage-pr-7&"*) echo 71 ;;
  *"/artifacts?name=usage-issue-5&"*) [ -e "$WORK/51.zip" ] && echo 51 || true ;;
  *"/artifacts?name="*) ;;
  *"/artifacts/71/zip") cat "$WORK/71.zip" ;;
  *"/artifacts/51/zip") cat "$WORK/51.zip" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
# zip を作るコマンドはないことがあるので、unzip を偽物にし、中身をそのまま出す
printf '#!/usr/bin/env bash\ncat "$2"\n' > "$work/bin/unzip"
cat > "$work/bin/curl" <<'CURL'
#!/usr/bin/env bash
echo "$*" >> "$WORK/curl-args"
while [ $# -gt 1 ]; do
  case "$1" in
    -o) out="$2" ;;
    -H) cp "${2#@}" "$WORK/headers" ;;
    --data-binary) data="${2#@}" ;;
  esac
  shift
done
case "$1" in
  */otel/v1/traces) cp "$data" "$WORK/trace.json"; echo "${TRACE_RESPONSE:-{\}}" > "$out"; printf '%s' "${TRACE_CODE:-200}" ;;
  */scores) cp "$data" "$WORK/scores.json"; echo '{}' > "$out"; printf '%s' "${SCORE_CODE:-202}" ;;
esac
CURL
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH"

git init -q --bare "$work/origin.git"
git init -q -b main "$work/repo"
cd "$work/repo" || exit 1
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git remote add origin "$work/origin.git"
git push -q origin main

echo "--- 数える"
usage() { # usage <ワークフロー> <終わった時刻> <額>
  jq -n --arg w "$1" --arg at "$2" --argjson cost "$3" '{workflow: $w, finished_at: $at, turns: 9, cost_usd: $cost, duration_ms: 60500, models: ["claude-opus-5-6"]}'
}
usage ai-implement 2026-01-01T01:00:00Z 1.5 > "$work/51.zip"
usage ai-fix 2026-01-01T03:00:00Z 0.25 > "$work/71.zip"
jq -n '
  def c($who; $body): {author: {login: $who}, body: $body};
  def thread: {comments: {nodes: .}};
  def commit($who; $message; $parents): {commit: {message: $message, parents: {totalCount: $parents}, author: {name: $who, user: {login: $who}}}};
  [{number: 7, createdAt: "2026-01-01T02:00:00Z", mergedAt: "2026-01-01T04:30:00Z", headRefName: "ai/issue-5-1", author: {login: "kakehashi-ai"}, timelineItems: {nodes: [{label: {name: "PR_影響小"}}, {label: {name: "PR_確認不要"}}, {label: {name: "PR_確認待ち"}}]},
    closingIssuesReferences: {nodes: [{number: 5, createdAt: "2026-01-01T00:00:00Z"}]},
    commits: {nodes: [commit("kakehashi-ai[bot]"; "feat: 最初"; 1), commit("kakehashi-ai[bot]"; "fix: 自動修正"; 1),
      commit("kakehashi-ai[bot]"; "Merge main"; 2), commit("kakehashi-ai[bot]"; "docs: 手元\n\nCo-Authored-By: Claude Opus"; 1), commit("owner"; "docs: 人間"; 1)]},
    reviews: {nodes: [
      c("owner"; "本文の指摘") + {databaseId: 11, state: "COMMENTED"}, c("owner"; "よいです") + {databaseId: 12, state: "APPROVED"},
      c("owner"; "") + {databaseId: 13, state: "COMMENTED"}]},
    comments: {nodes: [
      c("owner"; "これは何?") + {databaseId: 21},
      c("kakehashi-ai"; "[レビューの本文](#x)への返信です。\n\n**対応しました**（abc1234）。\n\n<!-- ai-fix:review-11 -->") + {databaseId: 22},
      c("kakehashi-ai"; "[コメント](#x)への返信です。\n\n**ファイルの変更はありません。**\n\n前に直しています（abc1234）。\n\n<!-- ai-fix:comment-21 -->") + {databaseId: 23},
      c("owner"; "Claude Code からの返信です。説明") + {databaseId: 24}, c("other"; "通りすがり") + {databaseId: 25}]},
    reviewThreads: {nodes: [
      ([c("owner"; "秘密の文章 直して"), c("kakehashi-ai"; "ご指摘のとおりです。変えました（def5678）。")] | thread),
      ([c("owner"; "決めて"), c("kakehashi-ai"; "**確認させてください。** 案1（abc1234）か案2")] | thread),
      ([c("kakehashi-reviewer"; "AI の指摘"), c("kakehashi-ai"; "**対応しました**（abc1234）。")] | thread),
      ([c("kakehashi-reviewer"; "AI の指摘2"), c("kakehashi-ai"; "対応しました（abc1234）。"), c("owner"; "ありがとう")] | thread)]}}]
  | . + [.[0] | .number = 9 | .timelineItems.nodes = [{label: {name: "PR_影響小"}}, {label: {name: "PR_確認待ち"}}]]
  | . + [.[0] | .number = 8 | .headRefName = "docs/x" | .timelineItems.nodes = [] | .closingIssuesReferences.nodes = [] | (.commits, .reviews, .comments, .reviewThreads).nodes = []]' > "$work/prs.json"
# 中止した実行と、PR を作る前の実行は数えない
echo '{"workflow_runs":[{"run_attempt":1,"created_at":"2026-01-01T02:09:00Z","conclusion":"success"},{"run_attempt":1,"created_at":"2026-01-01T02:05:00Z","conclusion":"failure"},
  {"run_attempt":1,"created_at":"2026-01-01T02:01:00Z","conclusion":"cancelled"},{"run_attempt":1,"created_at":"2025-12-01T00:00:00Z","conclusion":"success"}]}' > "$work/ci.json"
collect() { rm -rf "$work/out"; DAYS="${1:-3}" RESEND="${2:-false}" OUT="$work/out" bash "$scripts/collect-metrics.sh" > "$work/log" 2>&1; }
value() { jq -c "$1" "$work/out/7.json"; }
collect; check "マージされた PR を数える" "0/count=3" "$?/$(tail -n 1 "$GITHUB_OUTPUT")"
check "AI の PR だけを、マージした日で探す" "author:app/kakehashi-ai merged:>=$(date -u -d '3 days ago' +%F)" "$(grep -oE 'author:.*merged:>=[0-9-]+' "$work/search")"
check "人間の指摘は、AI がコミットを書いて返信したものだけを数える" 2 "$(value .human_findings)"
check "変えなかったもの、確認を求めたもの、AI の指摘への感想は、質問に数える" 3 "$(value .human_questions)"
check "AI レビューの指摘を数える" 2 "$(value .ai_findings)"
check "最初に終わった CI の結果を使う" false "$(value .first_ci_passed)"
check "確認不要の後に、人間のコメントで確認待ちに変わっても、確認不要と記録する" false "$(value .judged_human_review_needed)"
check "影響レベルが小でも、確認待ちだけなら、確認が要ると記録し、判定がなければ空にする" "true null" "$(jq .judged_human_review_needed "$work/out/9.json") $(jq .judged_human_review_needed "$work/out/8.json")"
rm "$work/out/9.json"
jq 'map(select(.number != 9))' "$work/prs.json" > "$work/p.json" && mv "$work/p.json" "$work/prs.json"
check "自動修正の push は、取り込みと手元のコミットを除いて数える" 1 "$(value .fix_pushes)"
check "AI が確認を求めた回数を数える" 1 "$(value .ai_questions)"
check "人間のコミットと、自動実装の PR を手元で直したコミットを数える" 2 "$(value .manual_commits)"
check "自動実装は、Issue の登録からの時間を出す" '["auto",5,4.5]' "$(value '[.made_by, .issue, .hours]')"
check "Issue と PR の使用量を合わせる" '["ai-implement","ai-fix",1.75]' "$(value '[.usage[].workflow, .cost_usd]')"
check "手元の PR は、作成からの時間を出し、使用量がなければ空にする" '["local",null,2.5,null]' "$(jq -c '[.made_by, .issue, .hours, .cost_usd]' "$work/out/8.json")"
check "文章を書かない" 0 "$(grep -cE '秘密の文章|自動修正|本文の指摘' "$work/out/7.json")"
check "やり直していない CI では、1回目の結果を読みに行かない" なし "$([ -e "$work/attempts" ] && echo あり || echo なし)"
cp "$work/ci.json" "$work/ci-original.json"
echo '{"workflow_runs":[{"id":9,"run_attempt":2,"created_at":"2026-01-01T02:05:00Z","conclusion":"success"}]}' > "$work/ci.json"
collect; check "やり直して成功した CI は、1回目の結果を使う" false "$(value .first_ci_passed)"
mv "$work/ci-original.json" "$work/ci.json"
collect x; check "日数が数字でなければ止める" 1 "$?"

echo "--- metrics ブランチに残す"
save() { bash "$scripts/save-metrics.sh" "$work/out" > "$work/log" 2>&1; }
saved() { git -C "$work/origin.git" show "metrics:prs/$1.json" | jq -c "$2"; }
collect; save; check "ブランチがなければ作る" "0/1/prs/7.json prs/8.json" "$?/$(git -C "$work/origin.git" rev-list --count metrics)/$(git -C "$work/origin.git" ls-tree -r --name-only metrics | paste -sd' ')"
collect; check "記録済みの PR は数えない" count=0 "$(tail -n 1 "$GITHUB_OUTPUT")"
collect 3 true; save; check "変わっていなければ、コミットを増やさない" "0/1" "$?/$(git -C "$work/origin.git" rev-list --count metrics)"
check "記録済みの使用量と同じ成果物を、二重に数えない" "2/1.75" "$(value '.usage | length')/$(value .cost_usd)"
mv "$work/51.zip" "$work/51-gone"
collect 3 true; check "成果物が一部だけ消えても、送る使用量は減らない" "2/1.75" "$(value '.usage | length')/$(value .cost_usd)"
jq '.human_findings = 9' "$work/out/7.json" > "$work/7" && mv "$work/7" "$work/out/7.json"; rm "$work/out/8.json"
save; mv "$work/51-gone" "$work/51.zip"
check "数え直しても、前の使用量とほかの PR を残す" "9 1.75 2 local" "$(saved 7 .human_findings) $(saved 7 .cost_usd) $(git -C "$work/origin.git" rev-list --count metrics) $(saved 8 .made_by | tr -d '"')"
cp "$work/prs.json" "$work/prs-original.json"
jq 'map(.timelineItems.nodes = [{label: {name: "PR_確認待ち"}}])' "$work/prs-original.json" > "$work/prs.json"
collect 3 true; check "ラベルの付け方が変わっても、確認が要るかどうかの判定は、最初に記録した値を残す" "false null" "$(value .judged_human_review_needed) $(jq .judged_human_review_needed "$work/out/8.json")"
mv "$work/prs-original.json" "$work/prs.json"
check "作業フォルダと main には触らない" "/1" "$(git status --short)/$(git -C "$work/origin.git" rev-list --count main)"
touch "$work/out/x.json"; save; check "番号ではないファイルがあれば止める" 1 "$?"

echo "--- Langfuse に送る"
collect 3 true; rm "$work/out/8.json"
export LANGFUSE_BASE_URL=https://example.invalid LANGFUSE_PROJECT_ID=p1 LANGFUSE_SECRET_KEY=sk-lf-test
send() { rm -f "$work/scores.json"; bash "$scripts/send-metrics.sh" "$work/out" > "$work/log" 2>&1; }
span() { jq -c ".resourceSpans[0].scopeSpans[0].spans | $1" "$work/trace.json"; }
send; check "トレースと点数を送る" 0 "$?"
check "全体の区間の中に、Claude が動いた分を並べる" '["PR #7","ai-implement","ai-fix"]' "$(span 'map(.name)')"
check "全体の区間に、リンクと数えた数字を付ける" '["https://github.com/o/r/pull/7","https://github.com/o/r/issues/5","auto",2,false,1.75]' \
  "$(span '[.[0].attributes[] | select(.key | test("observation.(input|output)")).value.stringValue | fromjson] | add | [.pr, .issue, .made_by, .human_findings, .first_ci_passed, .cost_usd]')"
check "番号の長さを OpenTelemetry に合わせ、親をつなぐ" '[true,true,true]' "$(span '. as $s | [all(.[]; .traceId | test("^[0-9a-f]{32}$")), (map(.spanId) | all(.[]; test("^[0-9a-f]{16}$")) and (unique | length) == 3), all($s[1:][]; .parentSpanId == $s[0].spanId)]')"
check "使用量の額を送る" '"{\"total\":1.5}"' "$(span '.[1].attributes[] | select(.key == "langfuse.observation.cost_details").value.stringValue')"
check "点数の種類を分け、マージの時刻を付ける" '[2,"NUMERIC",0,"BOOLEAN","2026-01-01T04:30:00Z"]' \
  "$(jq -c '(map({key: .name, value: .}) | from_entries) as $s | [$s.human_findings.value, $s.human_findings.dataType, $s.first_ci_passed.value, $s.first_ci_passed.dataType, $s.hours.timestamp]' "$work/scores.json")"
check "鍵をコマンドの引数に書かず、ヘッダーで渡す" "0/1" "$(grep -c sk-lf-test "$work/curl-args")/$(grep -c '^Authorization: Bearer sk-lf-test$' "$work/headers")"
jq '.usage[0].tools = [
  {name: "Bash", command: "pnpm", subagent: false, status: "error", started_at: "2026-01-01T00:59:30.25Z", ended_at: "2026-01-01T00:59:40Z"},
  {name: "Read", command: null, subagent: true, status: "ok", started_at: null, ended_at: null}]' "$work/out/7.json" > "$work/7" && mv "$work/7" "$work/out/7.json"
send; check "使った道具を、Claude が動いた分の中に並べる" '["PR #7","ai-implement","Bash: pnpm","Read","ai-fix"]' "$(span 'map(.name)')"
check "道具の時刻は細かいまま送り、なければ Claude が動き始めた時刻にする" '["1767229170250000000","1767229180000000000",true]' \
  "$(span '[.[2].startTimeUnixNano, .[2].endTimeUnixNano, .[3].startTimeUnixNano == .[1].startTimeUnixNano]')"
check "失敗した道具が分かり、番号が重ならない" '["ERROR",5,true]' \
  "$(span '[(.[2].attributes[] | select(.key == "langfuse.observation.level").value.stringValue), (map(.spanId) | unique | length), (.[1].spanId as $id | all(.[2:4][]; .parentSpanId == $id and (.spanId | test("^[0-9a-f]{16}$"))))]')"
tool_counts() { span "[.[] | select(.name == \"$1\").attributes[] | select(.key | test(\"metadata.tool\")).value.stringValue]"; }
check "道具の回数を送り、道具の記録がない古い使用量では送らない" '["2","1","0"] []' "$(tool_counts ai-implement) $(tool_counts ai-fix)"
jq '.usage[1].tools = []' "$work/out/7.json" > "$work/7" && mv "$work/7" "$work/out/7.json"
send; check "道具を使わなかったときは、0回と送る" '["0","0","0"]' "$(tool_counts ai-fix)"

# 0番目の Bash の後に、1番目の Agent が別の Claude を呼び出し、その Claude が2番目の Read を使った記録
cp "$work/out/7.json" "$work/7-flat.json"
jq '.usage[0].tools = [
  {name: "Bash", command: "pnpm", agent: null, subagent: false, parent: null, status: "ok", started_at: null, ended_at: null},
  {name: "Agent", command: null, agent: "goldfish-review", subagent: false, parent: null, status: "ok", started_at: null, ended_at: null},
  {name: "Read", command: null, agent: null, subagent: true, parent: 1, status: "ok", started_at: null, ended_at: null}]' "$work/7-flat.json" > "$work/out/7.json"
send; check "別の Claude の道具を、呼び出した道具の下に並べ、呼び出した Claude の種類を出す" \
  '[["ai-implement","PR #7"],["Bash: pnpm","ai-implement"],["Agent: goldfish-review","ai-implement"],["Read","Agent: goldfish-review"]]' \
  "$(span '(map({key: .spanId, value: .name}) | from_entries) as $names | [.[1:5][] | [.name, $names[.parentSpanId]]]')"
check "別の Claude の呼び出しを、道具と分ける" '["tool","agent","tool"]' "$(span '[.[2:5][].attributes[] | select(.key == "langfuse.observation.type").value.stringValue]')"
cp "$work/7-flat.json" "$work/out/7.json"

openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=test -keyout "$work/private.pem" -out "$work/certificate.pem" 2> /dev/null
echo '{"prompt":"秘密の依頼","output":"秘密の結果","inputs":[{"command":"./pnpm build"},{}],"answers":[null,"秘密の回答"],"replies":[{"at":"2026-01-01T00:59:35Z","subagent":false,"text":"秘密の返答"},{"at":"x","subagent":true,"text":"時刻なし"}]}' > "$work/transcript.json"
openssl cms -encrypt -binary -aes-256-gcm -outform DER -in "$work/transcript.json" -out "$work/transcript.cms" "$work/certificate.pem"
base64 -w0 "$work/transcript.cms" > "$work/transcript.txt"
jq --rawfile t "$work/transcript.txt" '.usage[0] += {transcript: $t, version: "0123abc", run_id: 123}' "$work/out/7.json" > "$work/7" && mv "$work/7" "$work/out/7.json"
attribute() { span "[.[] | select(.name == \"$1\").attributes[] | select(.key == \"langfuse.$2\").value.stringValue] | join(\"|\")"; }
TRANSCRIPT_PRIVATE_KEY=$(cat "$work/private.pem") send
check "文章を開き、プロンプト、結果、コマンド、返答を送る" '0 "秘密の依頼" "秘密の結果" "{\"command\":\"./pnpm build\"}" "秘密の返答|時刻なし"' \
  "$? $(attribute ai-implement observation.input) $(attribute ai-implement observation.output) $(attribute "Bash: pnpm" observation.input) $(attribute 返答 observation.output)"
check "別の Claude が返した文章を、呼び出した道具の結果として送る" "\"秘密の回答\"" "$(attribute Read observation.output)"
check "指示の版と、実行ログ、PR、Issue へのリンクを送る" '"0123abc" "https://github.com/o/r/actions/runs/123" "https://github.com/o/r/pull/7" "https://github.com/o/r/issues/5"' \
  "$(attribute ai-implement version) $(attribute ai-implement observation.metadata.run_url) $(attribute ai-implement trace.metadata.pr_url) $(attribute ai-implement trace.metadata.issue_url)"
check "番号が重ならない" true "$(span '(map(.spanId) | unique | length) == length and all(.[]; .spanId | test("^[0-9a-f]{16}$"))')"
check "開いた文章をログに出さない" 0 "$(grep -c 秘密 "$work/log")"
send; check "開く鍵がなければ、数字と道具だけを送る" "0/0/1" "$?/$(grep -c 秘密 "$work/trace.json")/$(grep -c '文章を開けなかった' "$work/log")"
cp "$work/out/7.json" "$work/7-original.json"
check "字下げのない1行で送る" 1 "$(wc -l < "$work/trace.json")"
jq '.prompt = "長" * 1500000' "$work/transcript.json" > "$work/long.json"
openssl cms -encrypt -binary -aes-256-gcm -outform DER -in "$work/long.json" "$work/certificate.pem" | base64 -w0 > "$work/long.txt"
jq --rawfile t "$work/long.txt" '.usage[0].transcript = $t' "$work/7-original.json" > "$work/out/7.json"
TRANSCRIPT_PRIVATE_KEY=$(cat "$work/private.pem") send
check "文章で大きくなりすぎたら、文章だけを外して送る" '0/""/["2","1","0"]' "$?/$(attribute ai-implement observation.input)/$(tool_counts ai-implement)"
jq '.usage[0].tools = [range(5000) as $n | .usage[0].tools[0]]' "$work/7-original.json" > "$work/out/7.json"
send; check "道具の一覧でも大きくなりすぎたら、一覧も外し、点数は送る" "0/3/あり" "$?/$(span length)/$([ -e "$work/scores.json" ] && echo あり || echo なし)"
mv "$work/7-original.json" "$work/out/7.json"
TRANSCRIPT_PRIVATE_KEY=壊れた鍵 send; check "鍵が違うときも、数字と道具だけを送る" "0/0" "$?/$(grep -c 秘密 "$work/trace.json")"
save; check "metrics ブランチには、暗号化した文章も残さない" "0/null" "$?/$(saved 7 '.usage[0].transcript')"

first=$(span '.[0].traceId'); send; check "送り直しても、同じ番号になる" "$first" "$(span '.[0].traceId')"
TRACE_CODE=401 send; check "トレースを受け付けられなければ、失敗し、点数を送らない" "1/なし" "$?/$([ -e "$work/scores.json" ] && echo あり || echo なし)"
TRACE_RESPONSE='{"partialSuccess":{"rejectedSpans":"1"}}' send; check "一部だけ受け付けられたときも、失敗する" 1 "$?"
SCORE_CODE=207 send; check "点数の一部だけ受け付けられたときも、失敗する" 1 "$?"
LANGFUSE_SECRET_KEY="" send; check "鍵がなければ、登録する場所を知らせて失敗する" "1/1" "$?/$(grep -c 'Environment「langfuse」' "$work/log")"

echo "--- 4つのワークフローの使用量"
# 別の Claude を呼び出した記録。a が呼び出し、呼び出された Claude が b を使う
jq -n '[
  {type: "assistant", parent_tool_use_id: null, message: {content: [
    {type: "tool_use", id: "x", name: "Bash", input: {command: "git status"}},
    {type: "tool_use", id: "a", name: "Agent", input: {subagent_type: "goldfish-review", prompt: "秘密の頼み"}},
    {type: "tool_use", id: "n", name: "Agent", input: {subagent_type: "秘密の種類"}}]}},
  {type: "assistant", parent_tool_use_id: "a", message: {content: [{type: "tool_use", id: "b", name: "Read", input: {}}, {type: "text", text: "途中"}]}},
  {type: "user", parent_tool_use_id: "a", message: {content: [{type: "tool_result", tool_use_id: "b", content: "ファイルの中身"}]}},
  {type: "user", message: {content: [{type: "tool_result", tool_use_id: "a", content: [{type: "text", text: "指摘なし"}]}]}},
  {type: "result", num_turns: 1, total_cost_usd: 0.1, duration_ms: 1000, result: "終わり"}]' > "$work/nested.json"
jq -n '
  def use($id; $name; $input): {type: "tool_use", id: $id, name: $name, input: $input};
  def result($id; $error): {type: "tool_result", tool_use_id: $id, is_error: $error, content: "秘密"};
  [{type: "assistant"}, {type: "user", message: {content: "秘密"}},
   {type: "assistant", timestamp: "2026-01-01T00:00:01.5Z", parent_tool_use_id: null, message: {content: [{type: "text", text: "秘密"},
     use("a"; "Bash"; {command: "./pnpm build 秘密"}), use("b"; "Read"; {file_path: "秘密"})]}},
   {type: "user", timestamp: "2026-01-01T00:00:09Z", message: {content: [result("a"; true), result("b"; false)]}},
   {type: "assistant", timestamp: "秘密", parent_tool_use_id: "z", message: {content: [
     use("c"; "Bash"; {command: "秘密"}), use("d"; "秘密"; "秘密"), use("e"; "Write"; {})]}},
   {type: "user", message: {content: [result("e"; true)]}},
   {type: "result", num_turns: 3, total_cost_usd: 0.5, duration_ms: 1000, result: "秘密", permission_denials: [{tool_use_id: "e", tool_name: "秘密"}],
    modelUsage: {"claude-opus-5-6": {}, "sk-ant-x": {}}}]' > "$work/execution.json"
step() { # step <ワークフロー> <ステップの名前> : run の中身を出す
  awk -v name="- name: $2" 'index($0, name) { step=1 } step && /run: \|/ { run=1; next } run && NF && !/^          / { exit } run { sub(/^          /, ""); print }' "$workflows/$1.yml"
}
mkdir -p "$work/claude-prompts"
echo "依頼の文章" > "$work/claude-prompts/claude-prompt.txt"
encrypt() { # encrypt <実行の記録> : 文章を足し、開いた結果を opened.json に書く
  rm -f "$work/opened.json"
  EXECUTION_FILE="$1" CERTIFICATE=$(cat "$work/certificate.pem") CLAUDE_TOKEN=claude-token JOB_TOKEN=job-token bash -eo pipefail "$work/transcript.sh" > "$work/log" 2>&1 || return 1
  jq -e -r '.transcript // empty' "$work/usage.json" | base64 -d > "$work/opened.cms"
  openssl cms -decrypt -binary -inform DER -in "$work/opened.cms" -inkey "$work/private.pem" -out "$work/opened.json" 2> /dev/null
}
for name in ai-implement ai-review ai-fix ai-resolve-conflict; do
  step "$name" "使用量を、評価の記録のためにファイルに書く" > "$work/usage.sh"
  step "$name" "やり取りの文章を暗号化して、使用量のファイルに足す" > "$work/transcript.sh"
  EXECUTION_FILE="$work/execution.json" bash -eo pipefail "$work/usage.sh"
  check "$name は、数字と決まった語だけを書く" "[\"$name\",3,0.5,1000,[\"claude-opus-5-6\"],9]" "$(jq -c '[.workflow, .turns, .cost_usd, .duration_ms, .models, length]' "$work/usage.json")"
  check "$name は、道具の名前、コマンドの最初の1語、結果、時刻を書く" \
    '[["Bash","pnpm",false,"error","2026-01-01T00:00:01.5Z","2026-01-01T00:00:09Z"],["Read",null,false,"ok","2026-01-01T00:00:01.5Z","2026-01-01T00:00:09Z"],["Bash","other",true,"unknown",null,null],["other",null,true,"unknown",null,null],["Write",null,true,"denied",null,null]]' \
    "$(jq -c '[.tools[] | [.name, .command, .subagent, .status, .started_at, .ended_at]]' "$work/usage.json")"
  check "$name は、Claude が読み書きした文章を書かない" 0 "$(grep -c 秘密 "$work/usage.json")"
  encrypt "$work/execution.json"
  check "$name は、文章を暗号化して足す" '0 ["依頼の文章\n","秘密",5,"./pnpm build 秘密",["秘密"]]' \
    "$(grep -c 秘密 "$work/usage.json") $(jq -c '[.prompt, .output, (.inputs | length), .inputs[0].command, [.replies[].text]]' "$work/opened.json")"
  bash -eo pipefail "$work/usage.sh" 2> /dev/null || EXECUTION_FILE="$work/execution.json" bash -eo pipefail "$work/usage.sh"
  for secret in claude-token "$(printf job-token | base64)" "ghp_$(printf 'a%.0s' {1..20})"; do
    jq --arg secret "$secret" '.[-1].result = $secret' "$work/execution.json" > "$work/leak.json"
    encrypt "$work/leak.json"
    check "$name は、秘密の値が混ざっていれば文章を残さず、使用量は残す" "null 3" "$(jq -r '"\(.transcript) \(.turns)"' "$work/usage.json")"
  done
  EXECUTION_FILE="$work/nested.json" bash -eo pipefail "$work/usage.sh"
  check "$name は、別の Claude の種類と、呼び出した道具の番号を書く" '[["Bash",null,null],["Agent","goldfish-review",null],["Agent","other",null],["Read",null,1]]' \
    "$(jq -c '[.tools[] | [.name, .agent, .parent]]' "$work/usage.json")"
  check "$name は、呼び出しの番号の元の文字列と、別の Claude への頼みを、暗号化せずに書かない" "0 0" \
    "$(jq '[.tools[] | select(has("id") or has("caller"))] | length' "$work/usage.json") $(grep -c 秘密 "$work/usage.json")"
  encrypt "$work/nested.json"
  check "$name は、別の Claude が返した文章だけを、道具の結果から残す" '[null,"指摘なし","",null] 1 0' \
    "$(jq -c .answers "$work/opened.json") $(jq '.replies[0].parent' "$work/opened.json") $(grep -c ファイルの中身 "$work/opened.json")"
  check "$name は、集める側が探す名前で残す" 1 "$(grep -cE '^          name: usage-(pr|issue)-\$\{\{' "$workflows/$name.yml")"
done

if [ "$failures" -gt 0 ]; then
  echo "${failures} 件が期待と違います"
  exit 1
fi
echo "すべて期待どおりです"
