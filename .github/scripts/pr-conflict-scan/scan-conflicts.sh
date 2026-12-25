#!/usr/bin/env bash
# 開いている PR が main と競合しているか調べ、AI に解消させる PR を選び、解消させない PR にはラベルとコメントで知らせる。
#
# 目的
#   main が進むと、PR が競合してマージできなくなる。人間が気づいて手元で解消するまで、軽い変更でも止まったままになる。
#   AI が作った PR は AI に解消させ、AI に任せない PR は、ラベルで人間に知らせる。
#
# 全体の流れ
#
#   きっかけ: pr-conflict-scan.yml の scan ジョブ。main への push、PR の CI の開始、PR の番号を指定した手動の実行
#     1. 対象の PR を集める。main への push では開いている PR すべて、CI の開始ではその PR、手動の実行では指定した PR
#        GitHub が競合を計算し終えていない PR（UNKNOWN）があれば、待って集め直す（MERGEABLE_TRIES 回まで）
#     2. 競合していない PR から、ラベル LABEL を外す
#     3. 競合している PR を、次のように分ける
#          - Dependabot の PR: 何もしない。Dependabot が自分で rebase する
#          - kakehashi-ai が作った PR ではない、または Claude に変えさせないファイル（.github/workflows/ など）を変える PR … scripts/config-files/filter-config-files.sh
#            ラベルを付け、理由をコメントに書く。ラベルが付いていれば、もう知らせたので何もしない
#          - 今の版の CI を始めたのが、リポジトリの持ち主か kakehashi-ai[bot] ではない AI の PR: ラベルを付け、理由をコメントに書く。
#            CI がまだなければ、何もしない（CI の開始で調べ直す）
#          - ラベルが付いている AI の PR: 前に解消できなかったので、手動の実行のときだけ解消させる
#          - ほかの AI の PR: 解消させる
#   結果: ステップの出力に resolve（解消させる PR の JSON の配列。要素は pr、sha、branch と、取り込む main の版の main）を書く
#
# 使い方: bash .github/scripts/pr-conflict-scan/scan-conflicts.sh
# 使う環境変数: GH_TOKEN、GH_REPO、LABEL（競合を知らせるラベル）、HEAD_BRANCH（CI の開始のとき）、PR_NUMBER（手動のとき）、
#               MERGEABLE_TRIES（集め直す回数の上限）、MERGEABLE_WAIT（集め直すまでの秒数）と、
#               GitHub Actions が用意する GITHUB_*（GITHUB_REPOSITORY_OWNER を含む）
set -euo pipefail

fields=number,state,baseRefName,headRefName,headRefOid,isCrossRepository,author,labels,mergeable
manual=false
[ "$GITHUB_EVENT_NAME" != workflow_dispatch ] || manual=true

list_prs() {
  case "$GITHUB_EVENT_NAME" in
    workflow_dispatch) gh pr view "$PR_NUMBER" --json "$fields" | jq '[.]' ;;
    workflow_run) gh pr list --head "$HEAD_BRANCH" --state open --json "$fields" ;;
    *) gh pr list --state open --base main --limit 100 --json "$fields" ;;
  esac | jq -c '[.[] | select(.state == "OPEN" and .baseRefName == "main" and (.isCrossRepository | not))]'
}

# 競合しているかは、問い合わせを受けてから GitHub が計算するので、初めは UNKNOWN のことがある
tries=1
prs=$(list_prs)
while jq -e 'any(.[]; .mergeable == "UNKNOWN")' <<< "$prs" > /dev/null && [ "$tries" -lt "$MERGEABLE_TRIES" ]; do
  sleep "$MERGEABLE_WAIT"
  tries=$((tries + 1))
  prs=$(list_prs)
done
main_sha=$(gh api "repos/${GH_REPO}/commits/main" --jq .sha)

notify() { # notify <PR の番号> <理由>
  echo "#$1: ラベルを付け、知らせます"
  gh pr edit "$1" --add-label "$LABEL"
  printf 'このPRは main と競合しています。%s\n\n解消すると、ラベル「%s」は自動で外れます。\n' "$2" "$LABEL" > "$RUNNER_TEMP/notice.md"
  gh pr comment "$1" --body-file "$RUNNER_TEMP/notice.md"
}

resolve='[]'
while IFS= read -r pr; do
  [ -n "$pr" ] || continue
  get() { jq -r "$1" <<< "$pr"; }
  number=$(get .number)
  has=$(jq --arg label "$LABEL" 'any(.labels[]; .name == $label)' <<< "$pr")
  case "$(get .mergeable)" in
    MERGEABLE)
      if [ "$has" = true ]; then
        echo "#${number}: 競合が解消したので、ラベルを外します"
        gh pr edit "$number" --remove-label "$LABEL"
      else
        echo "#${number}: 競合していません"
      fi
      continue ;;
    CONFLICTING) ;;
    *) echo "::warning::#${number}: 競合しているか、GitHub が計算し終えませんでした。次の main への push か、PR への push で調べ直します"; continue ;;
  esac

  author=$(get .author.login)
  if [[ "$author" == *dependabot* ]]; then
    echo "#${number}: Dependabot の PR は、Dependabot が自分で解消します"
    continue
  fi

  reason=""
  if [ "$author" != app/kakehashi-ai ]; then
    reason="kakehashi-ai[bot] が作った PR ではないため、AI は競合を解消しません。PR を作った人が、main を取り込んで解消してください。"
  else
    files=$(gh api --paginate "repos/${GH_REPO}/pulls/${number}/files?per_page=100" | jq -r '.[] | .filename, .previous_filename // empty')
    human_only=$(bash "$(dirname "$0")/../config-files/filter-config-files.sh" human-only <<< "$files" | sort -u | sed 's/.*/`&`/' | paste -sd, | sed 's/,/、/g')
    if [ -n "$human_only" ]; then
      reason="AI に変更させないファイル（${human_only}）を変える PR のため、AI は競合を解消しません。AI への制限を決めるファイルを、GitHub 上の AI に書き換えさせないためです。手元で解消するか、手元の Claude Code に頼んでください。"
    fi
  fi

  if [ -n "$reason" ]; then
    if [ "$has" = true ]; then echo "#${number}: 知らせ済みです"; else notify "$number" "$reason"; fi
    continue
  fi
  # Claude は PR の版のファイルを読み、ビルドスクリプトを実行する。そのジョブには Claude のトークンがあるので、
  # 信用する人が push した版だけを渡す。ai-review.yml と ai-fix.yml が CI の後に動く条件と同じ
  sha=$(get .headRefOid)
  pusher=$(gh api "repos/${GH_REPO}/actions/runs?head_sha=${sha}&event=pull_request&per_page=100" \
    --jq '[.workflow_runs[] | select(.name == "CI")] | sort_by(.created_at) | last | .triggering_actor.login // ""')
  if [ -z "$pusher" ]; then
    echo "#${number}: 今の版の CI がまだないので、CI の開始で調べ直します"
    continue
  fi
  if [ "$pusher" != "$GITHUB_REPOSITORY_OWNER" ] && [ "$pusher" != "kakehashi-ai[bot]" ]; then
    if [ "$has" = true ]; then echo "#${number}: 知らせ済みです"; else
      notify "$number" "今の版（\`${sha:0:7}\`）の CI を始めたのが、リポジトリの持ち主か kakehashi-ai[bot] ではないため、AI は競合を解消しません。AI は PR のファイルを読み、ビルドを実行するので、信用する人が push した版だけを扱います。内容を確かめ、手元で解消してください。"
    fi
    continue
  fi
  # 解消できなかった PR を main への push のたびにやり直すと、同じ失敗で Claude の利用枠を使い続ける
  if [ "$has" = true ] && [ "$manual" = false ]; then
    echo "#${number}: 前に AI が解消できなかったので、手動の実行まで待ちます"
    continue
  fi
  echo "#${number}: AI が解消します"
  resolve=$(jq -c --argjson pr "$number" --arg sha "$sha" --arg branch "$(get .headRefName)" --arg main "$main_sha" \
    '. + [{pr: $pr, sha: $sha, branch: $branch, main: $main}]' <<< "$resolve")
done < <(jq -c '.[]' <<< "$prs")

echo "resolve=$resolve" >> "$GITHUB_OUTPUT"
