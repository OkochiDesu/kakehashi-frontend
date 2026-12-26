#!/usr/bin/env bash
# claude-output/ のスクリプトと、それを使うワークフローを試す。
#
# 目的
#   検査が壊れても、エラーは出ず、トークンの入った成果物がそのまま公開される。
#   使用量の記録に文章が混ざっても、公開されるまで気づきにくい。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. トークンを入れたファイルを用意し、find-secrets.sh と save-result.sh が止めることを確かめる
#     2. 偽の実行の記録から使用量を書き、文章が暗号化されることを確かめる
#     3. ワークフローから「取り直す」ステップを取り出して動かし、Claude が書き換えたファイルを使わないことを確かめる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/claude-output/tests/test-claude-output.sh
#
# 前提
#   - 一時フォルダの中だけで動く。check-handoff.sh は、test-ai-implement.sh が試す
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows=$(cd "$scripts/../../workflows" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export RUNNER_TEMP="$work" GITHUB_RUN_ID=123 GITHUB_SHA=0123abc CLAUDE_TOKEN=claude-token JOB_TOKEN=job-token
failures=0
# 検査で見つかるべき文字列。このファイル自体が検査に掛からないように、分けて書く
fake_token="ghp""_aaaaaaaaaaaaaaaaaaaaaaaa"

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

echo "--- 秘密の値を探す"
find_in() { # find_in <中身> [引数...] : 終了コードと理由
  local content="$1" reason status=0
  shift
  printf '%s\n' "$content" > "$work/target.txt"
  reason=$(bash "$scripts/find-secrets.sh" "$@" "$work/target.txt") || status=$?
  echo "$status/$reason"
}
exact="1/トークンが含まれている" shape="1/トークンや秘密鍵のような文字列が含まれている" unreadable="1/トークンや秘密鍵が含まれていないかを、調べられない"
check "なければ通す" "0/" "$(find_in 問題なし)"
check "トークンの実値" "$exact" "$(find_in "a claude-token b")"
check "ジョブのトークンの base64" "$exact" "$(find_in "$(printf job-token | base64)")"
check "トークンの形" "$shape" "$(find_in "$fake_token")"
check "形だけを調べるときは、実値を探さない" "0/" "$(find_in claude-token --shapes-only)"
check "形だけを調べるときも、形は見つける" "$shape" "$(find_in "$fake_token" --shapes-only)"
check "トークンが空なら、通さない" "$unreadable" "$(CLAUDE_TOKEN="" find_in 問題なし)"
check "形だけを調べるときは、トークンが空でもよい" "0/" "$(CLAUDE_TOKEN="" JOB_TOKEN="" find_in 問題なし --shapes-only)"
check "読めない場所があれば、通さない" "$unreadable" "$(find_in 問題なし "$work/none")"
check "調べる場所がなければ、通さない" "$unreadable" "$(bash "$scripts/find-secrets.sh" --shapes-only | sed 's/^/1\//')"
check "標準入力も調べる" "$shape" "$(bash "$scripts/find-secrets.sh" --shapes-only - <<< "$fake_token" | sed 's/^/1\//')"

save_result() { # save_result <答え> : 終了コードと、書かれたファイル
  local status=0
  rm -f "$work/result.json"
  RESULT="$1" bash "$scripts/save-result.sh" "$work/result.json" > "$work/log" 2>&1 || status=$?
  echo "$status/$(cat "$work/result.json" 2> /dev/null)"
}
check "答えに問題がなければ、ファイルに書く" '0/{"a":1}' "$(save_result '{"a":1}')"
check "答えにトークンがあれば、ファイルを残さない" "1/" "$(save_result '{"a":"claude-token"}')"
check "見つけたトークンを、ログに出さない" 0 "$(grep -c claude-token "$work/log")"
check "答えが空なら失敗する" "1/" "$(save_result "")"

echo "--- 使用量と、やり取りの文章"
openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=test -keyout "$work/private.pem" -out "$work/certificate.pem" 2> /dev/null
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
     use("a"; "Bash"; {command: "pnpm build 秘密"}), use("b"; "Read"; {file_path: "秘密"})]}},
   {type: "user", timestamp: "2026-01-01T00:00:09Z", message: {content: [result("a"; true), result("b"; false)]}},
   {type: "assistant", timestamp: "秘密", parent_tool_use_id: "z", message: {content: [
     use("c"; "Bash"; {command: "秘密"}), use("d"; "秘密"; "秘密"), use("e"; "Write"; {})]}},
   {type: "user", message: {content: [result("e"; true)]}},
   {type: "result", num_turns: 3, total_cost_usd: 0.5, duration_ms: 1000, result: "秘密", permission_denials: [{tool_use_id: "e", tool_name: "秘密"}],
    modelUsage: {"claude-opus-5-6": {}, "sk-ant-x": {}}}]' > "$work/execution.json"
mkdir -p "$work/claude-prompts"
echo "依頼の文章" > "$work/claude-prompts/claude-prompt.txt"
encrypt() { # encrypt <実行の記録> : 文章を足し、開いた結果を opened.json に書く
  rm -f "$work/opened.json"
  EXECUTION_FILE="$1" CERTIFICATE=$(cat "$work/certificate.pem") bash "$scripts/write-usage.sh" "$name" > "$work/log" 2>&1 || return 1
  jq -e -r '.transcript // empty' "$work/usage.json" | base64 -d > "$work/opened.cms"
  openssl cms -decrypt -binary -inform DER -in "$work/opened.cms" -inkey "$work/private.pem" -out "$work/opened.json" 2> /dev/null
}
name=ai-fix
EXECUTION_FILE="$work/execution.json" bash "$scripts/write-usage.sh" "$name"
check "数字と決まった語だけを書く" "[\"$name\",3,0.5,1000,[\"claude-opus-5-6\"],9]" "$(jq -c '[.workflow, .turns, .cost_usd, .duration_ms, .models, length]' "$work/usage.json")"
check "道具の名前、コマンドの最初の1語、結果、時刻を書く" \
  '[["Bash","pnpm",false,"error","2026-01-01T00:00:01.5Z","2026-01-01T00:00:09Z"],["Read",null,false,"ok","2026-01-01T00:00:01.5Z","2026-01-01T00:00:09Z"],["Bash","other",true,"unknown",null,null],["other",null,true,"unknown",null,null],["Write",null,true,"denied",null,null]]' \
  "$(jq -c '[.tools[] | [.name, .command, .subagent, .status, .started_at, .ended_at]]' "$work/usage.json")"
check "Claude が読み書きした文章を書かない" 0 "$(grep -c 秘密 "$work/usage.json")"
encrypt "$work/execution.json"
check "文章を暗号化して足す" '0 ["依頼の文章\n","秘密",5,"pnpm build 秘密",["秘密"]]' \
  "$(grep -c 秘密 "$work/usage.json") $(jq -c '[.prompt, .output, (.inputs | length), .inputs[0].command, [.replies[].text]]' "$work/opened.json")"
for secret in claude-token "$(printf job-token | base64)" "ghp_$(printf 'a%.0s' {1..20})"; do
  jq --arg secret "$secret" '.[-1].result = $secret' "$work/execution.json" > "$work/leak.json"
  encrypt "$work/leak.json"
  check "秘密の値が混ざっていれば文章を残さず、使用量は残す" "null 3" "$(jq -r '"\(.transcript) \(.turns)"' "$work/usage.json")"
done
EXECUTION_FILE="$work/nested.json" bash "$scripts/write-usage.sh" "$name"
check "別の Claude の種類と、呼び出した道具の番号を書く" '[["Bash",null,null],["Agent","goldfish-review",null],["Agent","other",null],["Read",null,1]]' \
  "$(jq -c '[.tools[] | [.name, .agent, .parent]]' "$work/usage.json")"
check "呼び出しの番号の元の文字列と、別の Claude への頼みを、暗号化せずに書かない" "0 0" \
  "$(jq '[.tools[] | select(has("id") or has("caller"))] | length' "$work/usage.json") $(grep -c 秘密 "$work/usage.json")"
encrypt "$work/nested.json"
check "別の Claude が返した文章だけを、道具の結果から残す" '[null,"指摘なし","",null] 1 0' \
  "$(jq -c .answers "$work/opened.json") $(jq '.replies[0].parent' "$work/opened.json") $(grep -c ファイルの中身 "$work/opened.json")"

echo "--- ワークフローが使うスクリプト"
step() { # step <ワークフロー> <ステップの名前> : ステップの全体を出す
  awk -v name="      - name: $2" '/^      - / || /^      #/ || /^  [a-z]/ { p=0 } $0 == name { p=1 } p' "$workflows/$1.yml"
}
fetch="Claude の答えを調べるスクリプトを取り直す"
# Claude が書き換えた作業フォルダと、GitHub にある版を用意する
mkdir -p "$work/bin" "$work/remote/o-r-abc/.github/scripts" "$work/tampered/.github/scripts/claude-output"
cp -R "$scripts" "$work/remote/o-r-abc/.github/scripts/"
echo 'exit 0' > "$work/tampered/.github/scripts/claude-output/find-secrets.sh"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
[ "$*" = "api repos/o/r/tarball/abc" ] && [ -z "${FAIL_FETCH:-}" ] || exit 1
tar -czf - -C "$RUNNER_TEMP/remote" o-r-abc
GH
chmod +x "$work/bin/gh"
for name in ai-implement ai-fix ai-resolve-conflict; do
  step "$name" "$fetch" | sed -n '/run: |/,$p' | sed '1d; s/^          //' > "$work/fetch.sh"
  : > "$work/output"
  (cd "$work/tampered" && GITHUB_REPOSITORY=o/r VERSION=abc GITHUB_OUTPUT="$work/output" PATH="$work/bin:$PATH" bash -eo pipefail "$work/fetch.sh")
  dir=$(sed -n 's/^dir=//p' "$work/output")
  check "$name は、GitHub にある版を取り直す" same "$(diff -r "$scripts" "$dir" > /dev/null && echo same)"
  rm -rf "$dir"
  check "$name は、取り直せなければ止まる" 止まる "$(FAIL_FETCH=1 GITHUB_REPOSITORY=o/r VERSION=abc GITHUB_OUTPUT="$work/output" PATH="$work/bin:$PATH" bash -eo pipefail "$work/fetch.sh" > /dev/null 2>&1 && echo 進む || echo 止まる)"
  check "$name は、このワークフローの版を使い、失敗したコマンドを見落とさない" "1/1" \
    "$(step "$name" "$fetch" | grep -cF 'VERSION: ${{ github.workflow_sha }}')/$(step "$name" "$fetch" | grep -cxF '        shell: bash')"
  check "$name は、Claude が動いた後に取り直し、渡す前に調べる" "claude,fetch,check,upload" \
    "$(awk -v fetch="- name: $fetch" '/^        id: claude$/ { print "claude" } index($0, fetch) { print "fetch" } /run: bash "\$SCRIPTS\/check-handoff.sh"/ { print "check" } /- name: publish ジョブに渡す/ { print "upload" }' "$workflows/$name.yml" | paste -sd,)"
  check "$name は、Claude が動いた後に、作業フォルダの検査を使わない" 0 "$(grep -c 'bash .github/scripts/claude-output/' "$workflows/$name.yml")"
done
for name in ai-implement ai-review ai-fix ai-resolve-conflict; do
  check "$name は、自分の名前で使用量を書き、集める側が探す名前で残す" "1/1" \
    "$(grep -cE "write-usage.sh\"? $name\$" "$workflows/$name.yml")/$(grep -cE '^          name: usage-(pr|issue)-\$\{\{' "$workflows/$name.yml")"
done
for name in ai-review daily-improve; do
  check "$name は、答えを調べてから渡し、Claude にファイルを書き換える道具を渡さない" "1/0" \
    "$(grep -c 'bash .github/scripts/claude-output/save-result.sh' "$workflows/$name.yml")/$(grep -E '^ +--tools ' "$workflows/$name.yml" | grep -cE 'Bash|Edit|Write')"
done
check "トークンの形は、find-secrets.sh だけに書く" "" "$(grep -rlF 'sk-ant-[' "$workflows" "$scripts/.." --include='*.yml' --include='*.sh' --exclude-dir=tests | grep -v '/find-secrets.sh$')"

if [ "$failures" -gt 0 ]; then
  echo "${failures} 件が期待と違います"
  exit 1
fi
echo "すべて期待どおりです"
