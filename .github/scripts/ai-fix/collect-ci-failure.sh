#!/usr/bin/env bash
# CI の失敗を Claude に直させてよいかを決め、直させるなら、失敗したステップとログを1件の指摘にする。
#
# 目的
#   ダウンロードの失敗のように、コードを直しても治らない失敗を Claude に渡すと、利用枠を使うだけで終わる。
#   検査の設定を変える PR では、検査のほうをゆるめて成功させてしまうおそれもある。直せる失敗だけを選ぶ。
#
# 全体の流れ
#
#   きっかけ: select-findings.sh。CI の失敗で始まったとき
#     1. 設定を変える PR か、失敗したのが、コードを直せば治るステップ（fixable_steps）だけでなければ、直さない
#     2. この PR で CI の失敗を直した回数が MAX_CI_FIXES に達していれば、直さない
#     3. 失敗したステップと、ログの最後の部分を、1件の指摘にする
#   結果: 直さないときは、理由（PR に書く文）を標準出力に書く。直すときは何も出さず、指摘のファイルを書く。どちらも終了コード 0
#
# 使い方: bash .github/scripts/ai-fix/collect-ci-failure.sh <PR の番号> <指摘を書くファイル>
# 使う環境変数: GH_TOKEN、GH_REPO、CI_RUN_ID、CI_HEAD_SHA、CI_CONCLUSION（CI の実行の番号、版、結果）、MAX_CI_FIXES（直す回数の上限）、
#               CI_LABEL（人間に知らせるラベルの名前）、CONFIG_CHANGED（設定を変える PR なら true）と、GitHub Actions が用意する GITHUB_* と RUNNER_TEMP
set -euo pipefail

number="$1" findings="$2"
# CI のうち、コードを直せば治るステップ。ci.yml のステップ名を変えたら、ここも直す
fixable_steps=("アプリのビルドとテストを行う" "文書のリンク切れと、目次への載せ忘れを調べる")

leave() { # leave <直さない理由>
  echo "$1"
  echo
  echo "失敗した CI: [実行ログ](${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${CI_RUN_ID})（版 \`${CI_HEAD_SHA:0:7}\`）。人間が直して CI が成功すると、返信していない AI レビューの指摘がなければ、ラベル「${CI_LABEL}」は自動で外れます。"
  exit 0
}

# 設定には、CI の検査そのものも含まれる
[ "${CONFIG_CHANGED:-}" != true ] || leave "このPRは設定のファイルを変えるため、CI の失敗を AI では直しません。検査のほうをゆるめて、CI を成功させるのを防ぐためです。"
failed=$(gh run view "$CI_RUN_ID" --json jobs --jq '[.jobs[].steps[] | select(.conclusion == "failure") | .name] | unique | .[]')
unfixable=$(grep -vxF -f <(printf '%s\n' "${fixable_steps[@]}") <<< "$failed" || true)
if [ "$CI_CONCLUSION" != failure ] || [ -z "$failed" ] || [ -n "$unfixable" ]; then
  leave "CI が、コードを直しても治らない理由で失敗したため、AI では直しません（結果: \`${CI_CONCLUSION}\`、失敗したステップ: $(paste -sd, <<< "${failed:-なし}")）。GitHub Actions の障害やダウンロードの失敗なら、実行ログの「Re-run jobs」でやり直してください。"
fi
tried=$(gh api --paginate "repos/${GH_REPO}/issues/${number}/comments?per_page=100" \
  | jq -s '[add[] | select(.user.login == "kakehashi-ai[bot]" and .user.type == "Bot" and (.body | contains("<!-- ai-fix:ci-")))] | length')
[ "$tried" -lt "$MAX_CI_FIXES" ] || leave "CI の失敗を、AI がこの PR で${MAX_CI_FIXES}回直しましたが、まだ失敗しています。直せない失敗で利用枠を使い続けないように、自動で直すのをやめました。人間か手元の Claude Code が直してください。"
# ログは長いので、失敗に近い最後の部分だけを渡す。各行の先頭のジョブ名、ステップ名、時刻は除く
gh run view "$CI_RUN_ID" --log-failed | cut -f3- | sed -E 's/^[0-9]{4}-[0-9-]+T[0-9:.]+Z //' | tail -n 200 > "$RUNNER_TEMP/ci.log"
jq -n --argjson run "$CI_RUN_ID" --arg steps "$(paste -sd, <<< "$failed")" --rawfile log "$RUNNER_TEMP/ci.log" \
  '[{id: 1, kind: "ci", run: $run, place: "CI の失敗",
     talk: [{role: "CI", body: ("失敗したステップ: " + $steps + "\n\nログの最後の200行:\n\n````\n" + $log + "````")}]}]' > "$findings"
