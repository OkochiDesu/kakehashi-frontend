#!/usr/bin/env bash
# CodeQL のアラートから Issue を作り、アラートが閉じたら Issue も閉じる。
#
# 目的
#   CodeQL がコードの脆弱性を見つけても、アラートは Security タブに出るだけで、人間が見に行かないと気づかない。
#   アラートごとに Issue を作り、持ち主に知らせる。Issue の本文は Issue のフォームの見出しに合わせ、
#   持ち主が「Issue_Workflows実行依頼」を付ければ、そのまま自動実装に渡せるようにする。
#
# 全体の流れ
#
#   きっかけ: codeql-issues.yml。毎日1回と、手動の実行
#     1. CodeQL のアラートを、開いているものも閉じたものもすべて読む
#     2. このスクリプトが作った Issue を、作成者（GitHub Actions）と本文の目印（<!-- codeql-alert:番号 -->）で探す
#     3. 開いているアラートごとに、Issue の有無で分ける
#          - Issue がない: Issue を作り「Issue_確認待ち」を付ける
#          - 最後の Issue が「完了」で閉じてから1日以上たつ: 直っていないとコメントして開き直し、「Issue_確認待ち」にする
#          - 開いた Issue がある、または最後の Issue が「対応しない」で閉じた: 何もしない
#     4. 開いている Issue のうち、アラートが閉じたもの（直った、人間が閉じた）は、理由をコメントして閉じる
#   結果: 作った Issue、開き直した Issue、閉じた Issue を出力する。どれもなければ何もしない
#
# 使い方: bash .github/scripts/codeql-issues/sync-issues.sh
# 使う環境変数: GH_TOKEN、GH_REPO と、GitHub Actions が用意する GITHUB_REPOSITORY_OWNER
#
# 前提
#   - トークンに、アラートを読む権限（security-events: read）と Issue を書く権限（issues: write）が要る
#   - 対象は、重大度にかかわらず、CodeQL のすべてのアラート
#   - 同じアラートの Issue は1つだけ作る。「対応しない」で閉じた Issue は開き直さない。人間が閉じた判断を残すため
#   - 作成者も確かめるのは、公開のリポジトリでは誰でも目印入りの Issue を作れ、それで知らせを止められるため
#   - 「完了」で閉じてから1日待つのは、自動実装の PR のマージで Issue が閉じた直後は、main の CodeQL がまだ動き終えておらず、
#     アラートが開いたままのことがあるため
#   - 状態のラベルは scripts/ai-implement/set-status.sh で付け替える
#   - Issue は公開される。アラートの場所と種類を書くことは、持ち主が決めた（docs/adr/infra-0018-codeql-alert-issues.md）
#   - Issue は GitHub Actions のトークンで作るので、Issue の作成で動くワークフロー（label-new-issue.yml）は動かない
set -euo pipefail

marker_re='<!-- codeql-alert:([0-9]+) -->'

# --paginate は、ページごとの配列を続けて出すので、1つの配列にまとめる
alerts=$(gh api --paginate "repos/${GH_REPO}/code-scanning/alerts?tool_name=CodeQL&per_page=100" | jq -s 'add // []')
# GitHub Actions のトークンで作った Issue から、目印で、Issue の番号、状態、閉じた理由と時刻、アラートの番号の組を作る。
# 目印のない Issue は、match が何も返さないので入らない
issues=$(gh issue list --state all --limit 1000 --json number,state,stateReason,closedAt,author,body \
  | jq --arg re "$marker_re" '[.[] | select(.author.login == "app/github-actions")
      | ((.body // "") | match($re) | .captures[0].string | tonumber) as $alert
      | {number, state, stateReason, closedAt, alert: $alert}]')
reopen_before=$(date -u -d "24 hours ago" +%Y-%m-%dT%H:%M:%SZ)

created=0
reopened=0
while IFS= read -r alert; do
  number=$(jq -r '.number' <<< "$alert")
  mine=$(jq -c --argjson n "$number" '[.[] | select(.alert == $n)] | sort_by(.number)' <<< "$issues")
  if jq -e 'any(.[]; .state == "OPEN")' <<< "$mine" > /dev/null; then
    continue
  fi
  if [ "$(jq length <<< "$mine")" -gt 0 ]; then
    last=$(jq -c 'last' <<< "$mine")
    issue=$(jq -r '.number' <<< "$last")
    if jq -e --arg before "$reopen_before" '.stateReason == "COMPLETED" and .closedAt < $before' <<< "$last" > /dev/null; then
      gh issue reopen "$issue" --comment "CodeQL のアラート #${number} は、この Issue が完了で閉じてから1日以上たっても開いたままです。直っていないので、この Issue を開き直します。中身を確かめてから、もう一度「Issue_Workflows実行依頼」ラベルを付けてください。"
      ISSUE_NUMBER="$issue" bash "$(dirname "$0")/../ai-implement/set-status.sh" Issue_確認待ち
      reopened=$((reopened + 1))
    fi
    continue
  fi
  rule=$(jq -r '.rule.description // .rule.id' <<< "$alert")
  rule_id=$(jq -r '.rule.id' <<< "$alert")
  # セキュリティの重大度があれば、そちらを使う（Security タブの表示と同じ）
  severity=$(jq -r '.rule.security_severity_level // .rule.severity // "なし"' <<< "$alert")
  path=$(jq -r '.most_recent_instance.location.path // "不明"' <<< "$alert")
  line=$(jq -r '.most_recent_instance.location.start_line // "?"' <<< "$alert")
  message=$(jq -r '.most_recent_instance.message.text // ""' <<< "$alert")
  url=$(jq -r '.html_url' <<< "$alert")

  # 自動実装が変えられないファイルは、手元で直すよう書く
  if [ -n "$(bash "$(dirname "$0")/../config-files/filter-config-files.sh" human-only <<< "$path")" ]; then
    how="- \`${path}\` を、手元の Claude Code で直す。このファイルは自動実装では変えられないので、「Issue_Workflows実行依頼」ラベルは付けない"
  else
    how="- \`${path}\` の ${line} 行目の付近を直す"
  fi

  title="CodeQL のアラート #${number} を直す: ${rule}"
  body="### 目的

CodeQL が、\`${path}\` の ${line} 行目で「${rule}」を見つけました。このアラートの原因を直します。

- 規則: \`${rule_id}\`
- 重大度: ${severity}
- CodeQL のメッセージ: ${message}
- アラート: ${url}（読むには、このリポジトリへの書き込みの権限が要ります）

### 作るもの・変更するもの

${how}
- 直したことを確かめるテストを足す。テストで確かめられないときは、その理由を PR に書く

### 完了の条件

- [ ] アラートの原因になったコードを直している
- [ ] \`mise run build\` が成功する

### やらないこと

- アラートの原因と関係のない変更
- 誤検知と判断したときに、コードを変えて検出を避けること。そのときは直さずに、判断と理由を PR に書く

---
\`codeql-issues.yml\` が、CodeQL のアラートから作った Issue です。中身を確かめてから「Issue_Workflows実行依頼」ラベルを付けると、自動実装が直します。直さないときは、Security タブでアラートを閉じてください。次の毎日の実行で、この Issue も閉じます。

<!-- codeql-alert:${number} -->"
  gh issue create --title "$title" --body "$body" --label "Issue_確認待ち" --assignee "$GITHUB_REPOSITORY_OWNER"
  created=$((created + 1))
done < <(jq -c '.[] | select(.state == "open")' <<< "$alerts")

closed=0
while IFS= read -r issue; do
  number=$(jq -r '.number' <<< "$issue")
  alert_number=$(jq -r '.alert' <<< "$issue")
  alert=$(jq -c --argjson n "$alert_number" '[.[] | select(.number == $n)][0] // empty' <<< "$alerts")
  if [ -z "$alert" ]; then
    echo "#${number}: アラート #${alert_number} が見つからないので、Issue はそのままにします"
    continue
  fi
  state=$(jq -r '.state' <<< "$alert")
  case "$state" in
    open) continue ;;
    fixed)
      comment="CodeQL のアラート #${alert_number} は、直ったと判定されました。この Issue を閉じます。"
      reason=completed
      ;;
    *)
      dismissed=$(jq -r '[.dismissed_reason, .dismissed_comment] | map(select(. != null and . != "")) | join("、")' <<< "$alert")
      comment="CodeQL のアラート #${alert_number} は、Security タブで閉じられました（${state}${dismissed:+: ${dismissed}}）。この Issue を閉じます。"
      reason="not planned"
      ;;
  esac
  gh issue close "$number" --comment "$comment" --reason "$reason"
  closed=$((closed + 1))
done < <(jq -c '.[] | select(.state == "OPEN")' <<< "$issues")

echo "作った Issue: ${created} 件、開き直した Issue: ${reopened} 件、閉じた Issue: ${closed} 件"
