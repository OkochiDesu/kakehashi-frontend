#!/usr/bin/env bash
# setup-repository.sh が、比べるだけのときは何も変えず、--apply のときは足りない設定を作ることを試す。
#
# 目的
#   管理者の権限で main の保護を書き換えるので、誤りがあると、確認なしでマージできるようになる。本物の GitHub を使わずに確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. 偽の gh を用意し、一時フォルダのファイルを今の設定として返す。書き込みは、中身と一緒に記録する
#     2. 何も設定していないリポジトリと、すべて設定したリポジトリで動かし、書き込みと表示を期待と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/setup-repository/tests/test-setup-repository.sh
set -u

script="$(cd "$(dirname "$0")/.." && pwd)/setup-repository.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
export WORK="$work"
failures=0
check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 今の設定は、先頭に r を付け、パスの / を _ に変えた名前のファイルで返す。ないファイルは 404 と同じ
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
method=GET path="" filter="" input=""
shift
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift ;;
    --jq) filter="$2"; shift ;;
    --input) input=$(cat); shift ;;
    -f) case "$2" in query=mutation*) method=MUTATION ;; esac; shift ;;
    -F) shift ;;
    --silent) ;;
    *) path="$1" ;;
  esac
  shift
done
path="${path#repos/o/r}"; path="${path%%\?*}"
if [ "$method" != GET ]; then
  jq -cn --arg call "$method $path" --argjson body "${input:-null}" '{call: $call, body: $body}' >> "$WORK/log"
  [ "$path" != "${FAIL_WRITE:-なし}" ] || exit 1
  [ "$(jq -r '.name? // empty' <<< "${input:-null}")" != "${FAIL_NAME:-なし}" ] || { echo '{"message":"Validation Failed","errors":["App が入っていません",{"code":"invalid","message":"値が違います"}]}'; exit 1; }
  # Environment を作ると、ブランチの指定を読めるようになる
  case "$method $path" in "PUT /environments/"*) echo '{"branch_policies":[]}' > "$WORK/now/r${path//\//_}_deployment-branch-policies" ;; esac
  exit 0
fi
file="$WORK/now/r${path//\//_}"
[ -f "$file" ] || { echo '{"message":"Not Found"}'; exit 1; }
if [ -n "$filter" ]; then jq -r "$filter" "$file"; else cat "$file"; fi
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

now() { cat > "$work/now/r${1//\//_}"; } # now <パス> : 標準入力を今の設定にする
run() { # run <引数...>
  : > "$work/log"
  bash "$script" "$@" > "$work/out" 2>&1
  code=$?
}
empty() { # 作ったばかりのリポジトリ
  rm -rf "$work/now"; mkdir -p "$work/now"
  echo '{"permissions":{"admin":true},"has_wiki":true,"security_and_analysis":{}}' | now ""
  echo '{"data":{"repository":{"id":"R1","issueCreationPolicy":"ALL","pullRequestCreationPolicy":"ALL"}}}' | now graphql
  echo '[]' | now /rulesets
}
sent() { jq -c --arg call "$1" 'select(.call == $call) | .body' "$work/log"; } # sent <メソッド パス>

echo "--- 動かしてよいか"
empty
run; check "リポジトリの名前がなければ止まる" 2 "$code"
run r; check "持ち主のない名前では止まる" 2 "$code"
run o/r --aply; check "--apply の書き間違いでは止まる" 2 "$code"
MERGER_APP_ID=Iv23abc run o/r --apply; check "App ID に Client ID を入れたら、何も変えずに止まる" "2 0" "$code $(wc -l < "$work/log" | tr -d ' ')"
echo '{"permissions":{"admin":false}}' | now ""; MERGER_APP_ID=0 run o/r --apply; check "管理者でなければ、何も変えずに止まる" "1 0" "$code $(wc -l < "$work/log" | tr -d ' ')"
empty; run o/r --apply; check "--apply なのに App ID がなければ、何も変えずに止まる" "2 0" "$code $(wc -l < "$work/log" | tr -d ' ')"

echo "--- 作ったばかりのリポジトリ"
empty; run o/r; check "--apply がなければ、何も変えず、違いがあるので 1 で終わる" "1 0" "$code $(wc -l < "$work/log" | tr -d ' ')"
check "App ID がなければ、App のない保護と比べることを知らせる" 1 "$(grep -c '^注意  MERGER_APP_ID' "$work/out")"
check "すべての設定を、違うと表示する" "20 0" "$(grep -c '^違う' "$work/out") $(grep -c '^同じ' "$work/out")"
export MERGER_APP_ID=99
run o/r --apply
check "すべての設定を作る。鍵がないので 1 で終わる" "1 20 0" "$code $(grep -c '^直した' "$work/out") $(grep -c '^失敗' "$work/out")"
check "Environment は、main だけが使えるようにする" '{"name":"main","type":"branch"}' "$(sent "POST /environments/auto-merge/deployment-branch-policies")"
check "承認の保護を先に作る" "人間の承認 main の保護" "$(sent "POST /rulesets" | jq -r .name | paste -sd' ')"
check "自動マージの App は、承認だけを飛ばせる" "人間の承認:5,99 main の保護:5" "$(sent "POST /rulesets" | jq -r '"\(.name):\([.bypass_actors[].actor_id] | sort | map(tostring) | join(","))"' | paste -sd' ')"
check "main の保護で、CI と人間の作業の検査を必須にする" "check human-tasks" "$(sent "POST /rulesets" | jq -r '.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' | paste -sd' ')"
check "コミット ID で指定した Action は、その ID だけを許す" true "$(sent "PUT /actions/permissions/selected-actions" | jq '[.patterns_allowed[] | select(startswith("jdx/mise-action@"))] | length == 1 and (.[0] | test("@[0-9a-f]{40}$"))')"
check "ラベルで指定した Action は、すべての版を許す" true "$(sent "PUT /actions/permissions/selected-actions" | jq '.patterns_allowed | index("anthropics/claude-code-action@*") != null')"
check "足りない鍵を表示し、変数の値は変えない" "8 0" "$(grep '^ない' "$work/out" | grep -vc 'なくても動く') $(grep -c 'variables/' "$work/log")"
export MERGER_APP_ID=0
empty; run o/r --apply; check "App ID が 0 なら、飛ばせる相手を管理者だけにする" "0 5" "$(grep -c '^注意  MERGER_APP_ID' "$work/out") $(sent "POST /rulesets" | jq -r '.bypass_actors[].actor_id' | sort -u | paste -sd,)"
empty; FAIL_WRITE=/actions/permissions/workflow run o/r --apply; check "1つ直せなくても、残りを続け、1 で終わる" "1 1 19" "$code $(grep -c '^失敗' "$work/out") $(grep -c '^直した' "$work/out")"

approvals() { sent "$1" | jq -r 'select(.name == "main の保護") | .rules[] | select(.type == "pull_request") | .parameters.required_approving_review_count'; } # approvals <メソッド パス>
empty; run o/r --apply; check "承認の保護を作れたら、main の保護では承認を求めない" 0 "$(approvals "POST /rulesets")"
empty; FAIL_NAME=人間の承認 run o/r --apply; check "承認の保護を作れなければ、main の保護で承認を求める" "1 1" "$code $(approvals "POST /rulesets")"
check "GitHub が返した理由を表示する" "理由: App が入っていません|理由: 値が違います" "$(grep '^理由' "$work/out" | paste -sd'|')"

echo "--- すべて設定したリポジトリ"
export MERGER_APP_ID=99
full() {
  empty; run o/r --apply
  { sent "PATCH " | jq -s 'add + {permissions: {admin: true}, description: "ほかの項目"}'; } | now ""
  echo '{"data":{"repository":{"id":"R1","issueCreationPolicy":"COLLABORATORS_ONLY","pullRequestCreationPolicy":"COLLABORATORS_ONLY"}}}' | now graphql
  echo '{"build_type":"workflow","cname":null}' | now /pages
  echo '{}' | now /vulnerability-alerts
  for path in automated-security-fixes private-vulnerability-reporting; do echo '{"enabled":true}' | now /$path; done
  echo '{"state":"configured","query_suite":"default","languages":["actions"]}' | now /code-scanning/default-setup
  for path in actions/permissions actions/permissions/selected-actions actions/permissions/workflow actions/permissions/fork-pr-contributor-approval; do sent "PUT /$path" | now /$path; done
  for name in ai-implement ai-publish ai-review auto-merge github-pages langfuse; do
    echo '{"deployment_branch_policy":{"custom_branch_policies":true}}' | now /environments/$name
    echo '{"branch_policies":[{"id":1,"name":"main","type":"branch"}]}' | now /environments/$name/deployment-branch-policies
  done
  # GitHub が返す形に合わせ、決めていない項目も足す
  sent "POST /rulesets" | jq -s 'to_entries | map({id: (.key + 1), name: .value.name, source_type: "Repository"})' | now /rulesets
  sent "POST /rulesets" | jq -s '.[0] | (.rules[0].parameters.new_option) = true | .rules |= reverse' | now /rulesets/1
  sent "POST /rulesets" | jq -s '.[1] | .rules |= reverse' | now /rulesets/2
  while read -r path; do echo '{}' | now "/$path"; done <<'LIST'
environments/ai-implement/secrets/CLAUDE_CODE_OAUTH_TOKEN
environments/ai-publish/secrets/KAKEHASHI_AI_PRIVATE_KEY
environments/ai-review/secrets/KAKEHASHI_REVIEWER_PRIVATE_KEY
environments/auto-merge/secrets/KAKEHASHI_MERGER_PRIVATE_KEY
environments/auto-merge/variables/KAKEHASHI_MERGER_CLIENT_ID
environments/langfuse/secrets/LANGFUSE_SECRET_KEY
environments/langfuse/variables/LANGFUSE_PROJECT_ID
environments/langfuse/secrets/TRANSCRIPT_PRIVATE_KEY
LIST
}
full; run o/r; check "すべて同じで、必要な鍵もあれば、0 で終わる" "0 20 0" "$code $(grep -c '^同じ' "$work/out") $(grep -c '^違う' "$work/out")"
run o/r --apply; check "同じなら、--apply でも何も書き込まない" "0 0" "$code $(wc -l < "$work/log" | tr -d ' ')"
change() { jq "$2" "$work/now/r${1//\//_}" > "$work/changed"; mv "$work/changed" "$work/now/r${1//\//_}"; } # change <パス> <jq の式>
change /rulesets/2 '.bypass_actors += [{actor_id: 99, actor_type: "Integration", bypass_mode: "pull_request"}]'
run o/r; check "main の保護を飛ばせる相手が増えていれば、見つける" "1 違う  main の保護" "$code $(grep '^違う' "$work/out")"
run o/r --apply; check "今ある保護を書き換えて直す。2つ目は作らない" "0 PUT /rulesets/2" "$code $(jq -r .call "$work/log" | paste -sd' ')"
full; change /rulesets/2 'del(.rules[] | select(.type == "required_status_checks"))'; run o/r; check "必須の検査が外れていれば、見つける" "違う  main の保護" "$(grep '^違う' "$work/out")"
full; change /rulesets/1 '.enforcement = "disabled"'; run o/r; check "保護が無効なら、見つける" "違う  人間の承認" "$(grep '^違う' "$work/out")"
full; change /environments/ai-publish/deployment-branch-policies '.branch_policies += [{id: 2, name: "*", type: "branch"}]'
run o/r --apply; check "main のほかのブランチが鍵を使えるなら、その指定だけを消す" "0 DELETE /environments/ai-publish/deployment-branch-policies/2" "$code $(jq -r .call "$work/log" | paste -sd' ')"
full; change /environments/ai-publish/deployment-branch-policies '.branch_policies[0].type = "tag"'
run o/r; check "main という名前のタグが鍵を使えるなら、見つける" "1 違う  ai-publish" "$code $(grep '^違う' "$work/out")"
run o/r --apply; check "main のタグの指定を消し、main のブランチを足す" "DELETE /environments/ai-publish/deployment-branch-policies/1 POST /environments/ai-publish/deployment-branch-policies" "$(jq -r .call "$work/log" | paste -sd' ')"
full; change /environments/ai-publish '.deployment_branch_policy = null'; run o/r; check "Environment がブランチを限っていなければ、main の指定が残っていても見つける" "1 違う  ai-publish" "$code $(grep '^違う' "$work/out")"
full; change /rulesets/1 '.enforcement = "disabled"'; change /rulesets/2 '.enforcement = "disabled"'; FAIL_NAME=人間の承認 run o/r --apply; check "今ある承認の保護を直せないときも、main の保護で承認を求める" 1 "$(approvals "PUT /rulesets/2")"
full; rm "$work/now/r_environments_langfuse_secrets_LANGFUSE_SECRET_KEY"; run o/r; check "必要な鍵が1つでもなければ、1 で終わる" "1 0" "$code $(grep -c '^違う' "$work/out")"
full; rm "$work"/now/r_environments_auto-merge_*_KAKEHASHI_MERGER_*; run o/r; check "自動マージを使うなら、App の鍵と変数がなければ、1 で終わる" "1 0" "$code $(grep -c '^違う' "$work/out")"
change /rulesets/1 '.bypass_actors |= map(select(.actor_id == 5))'
MERGER_APP_ID=0 run o/r; check "自動マージを使わないなら、App の鍵と変数がなくても、0 で終わる" "0 設定も鍵も、すべてそろっています" "$code $(tail -1 "$work/out")"

if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
