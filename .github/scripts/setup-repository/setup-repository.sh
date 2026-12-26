#!/usr/bin/env bash
# リポジトリの GitHub の設定を、決めた内容と比べる。--apply を付けると、違うものを直す。
#
# 目的
#   この自動化を別のリポジトリで使うには、main の保護や Environment などの設定が要る。画面で1つずつ作ると、時間がかかり、間違えやすい。
#   1つのコマンドで同じ設定を作り、人間が行う作業（鍵の登録など）で足りないものも分かるようにする。
#
# 全体の流れ
#
#   きっかけ: 人間が手元で実行する。新しいリポジトリを作ったときと、設定が変わっていないかを確かめるとき
#     1. 設定を1つずつ読み、決めた内容と比べる。違えば表示し、--apply のときは直す
#     2. 登録されていないシークレットと変数を表示する。値はコピーできないので、登録は人間が行う
#   結果: 設定がすべて同じで、足りない鍵もなければ、終了コード 0。違うものか足りないものがあるか、直せなければ 1。
#         --apply のときは、直せたものは違いに数えない
#
# 使い方: bash .github/scripts/setup-repository/setup-repository.sh <持ち主/リポジトリ> [--apply]
# 使う環境変数: MERGER_APP_ID（自動マージの App の App ID。--apply では必須。自動マージを使わないなら 0）
#
# 前提
#   - リポジトリの管理者で gh にログインしておく。GitHub Actions では動かさない
#   - 手順の全体は docs/notes/new-repository.md。設定を変えるときは、このファイルを直して PR で確認してから --apply で反映する
#   - リポジトリの変数は直さない。急いで止めた自動マージ（AUTO_MERGE）を、オンに戻さないため
#   - 使ってよい Action は、ワークフローに書いてあるものから作る
set -euo pipefail

usage() { echo "使い方: setup-repository.sh <持ち主/リポジトリ> [--apply]" >&2; exit 2; }
[ $# -ge 1 ] && [ $# -le 2 ] || usage
[[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
[ "${2:---apply}" = --apply ] || usage
[[ "${MERGER_APP_ID:-0}" =~ ^[0-9]+$ ]] || { echo "MERGER_APP_ID は、数字だけの App ID にしてください（Client ID ではありません）" >&2; exit 2; }
repo="$1" apply="${2:-}"
# 指定を忘れたまま直すと、承認を飛ばせる相手から自動マージの App が外れ、自動マージが止まる
if [ "$apply" = --apply ] && [ -z "${MERGER_APP_ID:-}" ]; then
  echo "--apply には MERGER_APP_ID が必要です。自動マージの App の App ID を指定してください。自動マージを使わないなら 0 にします" >&2
  exit 2
fi
api="repos/$repo"
root=$(cd "$(dirname "$0")/../../.." && pwd)
different=0 failed=0 missing=0

if [ "$(gh api "$api" --jq .permissions.admin 2> /dev/null)" != true ]; then
  echo "::error::${repo} がないか、管理者の権限がありません。「gh auth status」で、管理者のアカウントかを確かめてください" >&2
  exit 1
fi

# 設定がないときも権限がないときも「なし」にする。権限がないだけなら、直すときに GitHub のエラーが出る
read_api() { # read_api <パス> <jq の式>
  local out
  if out=$(gh api "$1" 2> /dev/null); then jq -cS "$2" <<< "$out"; else echo なし; fi
}
send() { # send <メソッド> <パス> [送る JSON]
  local out
  if [ $# -eq 3 ]; then out=$(gh api -X "$1" "$2" --input - <<< "$3"); else out=$(gh api -X "$1" "$2"); fi && return
  # gh のエラーは「Validation Failed (HTTP 422)」だけのことがある。App が入っていない、などの理由は返答の errors にある
  jq -r '.errors[]? | if type == "string" then . else .message // tojson end | "理由: \(.)"' <<< "$out" >&2 2> /dev/null || true
  return 1
}
# 直せなかったら sync_failed を 1 にする
sync() { # sync <設定の名前> <今の値> <決めた値> <直すコマンド...>
  local name="$1" current="$2" desired
  desired=$(jq -cS . <<< "$3")
  shift 3
  sync_failed=0
  if [ "$current" = "$desired" ]; then echo "同じ  ${name}"; return; fi
  if [ "$apply" != --apply ]; then
    printf '違う  %s\n        今: %s\n        決めた値: %s\n' "$name" "$current" "$desired"
    different=1
  elif "$@"; then
    echo "直した  ${name}"
  else
    echo "失敗  ${name}（上のエラーを確かめてください）"
    failed=1 sync_failed=1
  fi
}

echo "--- リポジトリ"
features='{"has_issues":true,"has_wiki":false,"has_projects":false,"allow_merge_commit":true,"allow_squash_merge":true,"allow_rebase_merge":true,"allow_auto_merge":false,"delete_branch_on_merge":true}'
sync "機能とマージの方法" "$(read_api "$api" "with_entries(select(.key as \$k | $features | has(\$k)))")" "$features" send PATCH "$api" "$features"
create_policy='{"issueCreationPolicy":"COLLABORATORS_ONLY","pullRequestCreationPolicy":"COLLABORATORS_ONLY"}'
# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
query='query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { id issueCreationPolicy pullRequestCreationPolicy } }'
repository=$(gh api graphql -F owner="${repo%/*}" -F name="${repo#*/}" -f query="$query" --jq .data.repository)
limit_creation() {
  # shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
  gh api graphql --silent -f id="$(jq -r .id <<< "$repository")" -f query='mutation($id: ID!) {
    updateRepository(input: {repositoryId: $id, issueCreationPolicy: COLLABORATORS_ONLY, pullRequestCreationPolicy: COLLABORATORS_ONLY}) { clientMutationId } }'
}
sync "Issue と PR を作れる人（招待した人だけ）" "$(jq -cS 'del(.id)' <<< "$repository")" "$create_policy" limit_creation
write_pages() { send POST "$api/pages" '{"build_type":"workflow"}' 2> /dev/null || send PUT "$api/pages" '{"build_type":"workflow"}'; }
sync "Pages（構成の地図の公開先）" "$(read_api "$api/pages" '{build_type}')" '{"build_type":"workflow"}' write_pages

echo "--- 脆弱性の検査と通知"
alerts=なし
if gh api "$api/vulnerability-alerts" --silent 2> /dev/null; then alerts=true; fi
sync "Dependabot の通知" "$alerts" true send PUT "$api/vulnerability-alerts"
sync "Dependabot の脆弱性の更新" "$(read_api "$api/automated-security-fixes" .enabled)" true send PUT "$api/automated-security-fixes"
scanning='{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}'
sync "秘密の文字列の検査と、push の停止" "$(read_api "$api" '.security_and_analysis | {secret_scanning, secret_scanning_push_protection}')" "$scanning" \
  send PATCH "$api" "{\"security_and_analysis\":$scanning}"
sync "脆弱性の非公開の報告" "$(read_api "$api/private-vulnerability-reporting" .enabled)" true send PUT "$api/private-vulnerability-reporting"
# 言語は GitHub が選ぶ。反映には数分かかる
sync "CodeQL" "$(read_api "$api/code-scanning/default-setup" '{state, query_suite}')" '{"state":"configured","query_suite":"default"}' \
  send PATCH "$api/code-scanning/default-setup" '{"state":"configured","query_suite":"default"}'

echo "--- GitHub Actions"
permissions='{"enabled":true,"allowed_actions":"selected","sha_pinning_required":false}'
sync "使ってよい Action を一覧に限る" "$(read_api "$api/actions/permissions" '{enabled, allowed_actions, sha_pinning_required}')" "$permissions" send PUT "$api/actions/permissions" "$permissions"
# GitHub の Action は、一覧に書かなくても使える。コミット ID で指定したものは、その ID だけを許す。setup-bun は claude-code-action が中で使う
actions=$({ grep -rhoE '^ *(- )?uses: +[^ ]+' "$root/.github/workflows" "$root/.github/actions" | sed -E 's/.*uses: +//'; echo "oven-sh/setup-bun@*"; } \
  | grep -vE '^(\./|actions/|github/)' | sed -E '/@[0-9a-f]{40}$/! s/@.*/@*/' | jq -R . | jq -s '{github_owned_allowed: true, verified_allowed: false, patterns_allowed: unique}')
sync "使ってよい Action の一覧" "$(read_api "$api/actions/permissions/selected-actions" '.patterns_allowed |= unique')" "$actions" send PUT "$api/actions/permissions/selected-actions" "$actions"
token='{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'
sync "標準のトークンの権限（読み取りだけ）" "$(read_api "$api/actions/permissions/workflow" .)" "$token" send PUT "$api/actions/permissions/workflow" "$token"
fork='{"approval_policy":"all_external_contributors"}'
sync "外部の人の PR は、承認してから動かす" "$(read_api "$api/actions/permissions/fork-pr-contributor-approval" .)" "$fork" send PUT "$api/actions/permissions/fork-pr-contributor-approval" "$fork"

echo "--- Environment（main のワークフローだけが使える）"
write_environment() { # write_environment <名前>
  local policies id type name found=0
  if [ "$(read_api "$api/environments/$1" .deployment_branch_policy.custom_branch_policies)" != true ]; then
    send PUT "$api/environments/$1" '{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' || return 1
  fi
  policies=$(gh api "$api/environments/$1/deployment-branch-policies" --jq '.branch_policies[] | "\(.id) \(.type) \(.name)"') || return 1
  # main のほかのブランチやタグから鍵を使えないように、余分な指定を消す。main という名前のタグも消す
  while read -r id type name; do
    if [ -z "$id" ]; then continue; fi
    if [ "$type $name" = "branch main" ]; then found=1; continue; fi
    send DELETE "$api/environments/$1/deployment-branch-policies/$id" || return 1
  done <<< "$policies"
  [ "$found" = 1 ] || send POST "$api/environments/$1/deployment-branch-policies" '{"name":"main","type":"branch"}'
}
read_environment() { # read_environment <名前>
  local custom
  custom=$(read_api "$api/environments/$1" '.deployment_branch_policy.custom_branch_policies // false')
  if [ "$custom" = なし ]; then echo なし; return; fi
  echo "{\"branch_policies\":$(read_api "$api/environments/$1/deployment-branch-policies" '[.branch_policies[] | {name, type}]'),\"custom_branch_policies\":${custom}}"
}
for name in ai-implement ai-publish ai-review auto-merge github-pages langfuse; do
  sync "$name" "$(read_environment "$name")" '{"custom_branch_policies":true,"branch_policies":[{"name":"main","type":"branch"}]}' write_environment "$name"
done

echo "--- main の保護"
admin='{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}'
ruleset() { # ruleset <名前> <飛ばせる相手の JSON の配列> <決まりの JSON の配列>
  jq -n --arg name "$1" --argjson bypass "$2" --argjson rules "$3" \
    '{name: $name, target: "branch", enforcement: "active", conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}}, bypass_actors: ($bypass | sort_by(.actor_type)), rules: ($rules | sort_by(.type))}'
}
pull_request() { # pull_request <承認の数> <会話の解決を求めるなら true>
  jq -n --argjson count "$1" --argjson resolution "$2" '{type: "pull_request", parameters: {required_approving_review_count: $count, required_review_thread_resolution: $resolution,
    dismiss_stale_reviews_on_push: false, require_code_owner_review: false, require_last_push_approval: false, allowed_merge_methods: ["merge", "squash", "rebase"]}}'
}
sync_ruleset() { # sync_ruleset <ruleset の JSON>
  local name id current=なし
  name=$(jq -r .name <<< "$1")
  id=$(gh api "$api/rulesets?per_page=100" | jq -r --arg name "$name" '[.[] | select(.name == $name and .source_type == "Repository")][0].id // empty')
  # GitHub が後から足した項目は、決めた値がないので比べない
  if [ -n "$id" ]; then
    current=$(gh api "$api/rulesets/$id" | jq -cS --argjson desired "$1" '{name, target, enforcement, conditions, bypass_actors: ((.bypass_actors // []) | sort_by(.actor_type)),
      rules: ([.rules[] | . as $rule | ([$desired.rules[] | select(.type == $rule.type)][0].parameters // {}) as $known
        | if .parameters then .parameters |= with_entries(select(.key as $k | $known | has($k))) else {type} end] | sort_by(.type))}')
    sync "$name" "$current" "$1" send PUT "$api/rulesets/$id" "$1"
  else
    sync "$name" "$current" "$1" send POST "$api/rulesets" "$1"
  fi
}
# kakehashi-merger は「人間の承認」だけに入れる。「main の保護」に入れると、CI が失敗していても自動でマージできてしまう
if [ "${MERGER_APP_ID:-0}" != 0 ]; then
  approvers=$(jq -n --argjson admin "$admin" --argjson id "$MERGER_APP_ID" '[$admin, {actor_id: $id, actor_type: "Integration", bypass_mode: "pull_request"}]')
else
  [ -n "${MERGER_APP_ID:-}" ] || echo "注意  MERGER_APP_ID がないので、承認を飛ばせる App のない保護と比べます"
  approvers="[$admin]"
fi
# 15368 は GitHub Actions の番号。ほかのアプリが同じ名前の検査を成功にしても、数えない
checks='{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,"do_not_enforce_on_create":false,"required_status_checks":[{"context":"check","integration_id":15368},{"context":"human-tasks","integration_id":15368}]}}'
# 承認の要らない時間を作らないように、承認の保護を先に作る。作れなければ、「main の保護」で承認を求める
sync_ruleset "$(ruleset 人間の承認 "$approvers" "[$(pull_request 1 false)]")"
approvals=$sync_failed
sync_ruleset "$(ruleset "main の保護" "[$admin]" "[{\"type\":\"deletion\"},{\"type\":\"non_fast_forward\"},$(pull_request "$approvals" true),$checks]")"

echo "--- 人間が登録するもの（用意の仕方は docs/notes/new-repository.md）"
# <Environment、リポジトリなら -> <secrets か variables> <名前> <なくても動くなら、なくても動く>
while read -r environment kind name optional; do
  if [ "$environment" = auto-merge ] && [ "${MERGER_APP_ID:-}" = 0 ]; then optional="なくても動く。自動マージをしない"; fi
  place="Environment ${environment}" path="$api/environments/$environment/$kind/$name"
  if [ "$environment" = - ]; then place=リポジトリ path="$api/actions/$kind/$name"; fi
  if gh api "$path" --silent 2> /dev/null; then
    echo "ある  ${name}（${place}）"
  else
    echo "ない  ${name}（${place} の ${kind}）${optional:+: ${optional}}"
    [ -n "$optional" ] || missing=1
  fi
done <<'LIST'
ai-implement secrets CLAUDE_CODE_OAUTH_TOKEN
ai-publish secrets KAKEHASHI_AI_PRIVATE_KEY
ai-review secrets KAKEHASHI_REVIEWER_PRIVATE_KEY
auto-merge secrets KAKEHASHI_MERGER_PRIVATE_KEY
auto-merge variables KAKEHASHI_MERGER_CLIENT_ID
langfuse secrets LANGFUSE_SECRET_KEY
langfuse variables LANGFUSE_PROJECT_ID
langfuse secrets TRANSCRIPT_PRIVATE_KEY
- variables TRANSCRIPT_CERTIFICATE なくても動く。やり取りの文章が残らない
- variables CLAUDE_MAX_PARALLEL なくても動く。Claude が1件ずつ動く
- variables AUTO_MERGE なくても動く。自動マージをしない
LIST

echo "---"
[ "$failed" = 0 ] || echo "直せなかった設定があります"
[ "$different" = 0 ] || echo "決めた値と違う設定があります。直すときは --apply を付けて実行してください"
[ "$missing" = 0 ] || echo "登録が必要なシークレットか変数があります"
[ "$failed$different$missing" = 000 ] || exit 1
echo "設定も鍵も、すべてそろっています"
