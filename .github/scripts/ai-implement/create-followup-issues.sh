#!/usr/bin/env bash
# Claude が書いた確認が必要な点（1ファイル1件）から、確認用の Issue を作る。
#
# 目的
#   Claude が判断できなかったことを PR に書くだけだと、マージした後に見えなくなり、次の作業につながらない。
#   1件ずつ Issue にして、人間が答えてから実装を始められるようにする。
#
# 全体の流れ
#
#   きっかけ: create-pr.sh が、PR を作った後か、変更がなかったとき
#     1. ファイルを1つずつ読み、空のものと「なし」だけのものは飛ばす
#     2. 足りない見出しと回答欄を補い、Issue を作る（最大5件）
#     3. 作った Issue の一覧を、PR や元の Issue で知らせる文にする
#   結果: 知らせる文を標準出力に書く。書くことがなければ何も出さない。
#         作れなかったものがあれば、残りを作った後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-implement/create-followup-issues.sh <ファイルのフォルダ> <報告の元（PR の URL など）> <元の Issue のタイトル>
# 使う環境変数: GH_TOKEN、ISSUE_NUMBER、RUNNER_TEMP と、GitHub Actions が用意する GITHUB_*
#
# 前提
#   - Claude 自身には gh コマンドを渡さず、このスクリプトだけで Issue を作る
set -eu

dir="$1"
origin="$2"
title="$3"
max=5

run_url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
followup_list="$RUNNER_TEMP/followup-list.md"
report="$RUNNER_TEMP/followup-report.md"
body="$RUNNER_TEMP/followup-body.md"
: > "$followup_list"
count=0
failed=0

for file in "$dir"/*.md; do
  [ -f "$file" ] || continue
  # 空のファイルと、「なし」だけのファイルは飛ばす
  grep -qvE '^[[:space:]]*(なし|なし。)?[[:space:]]*$' "$file" || continue
  count=$((count + 1))
  if [ "$count" -gt "$max" ]; then
    echo "- ほかにもありますが、${max}件を超えたため Issue を作っていません（[実行ログ](${run_url})の成果物を確認してください）" >> "$followup_list"
    break
  fi

  # 見出しを見分けられるように、行末の空白と CR を除いたものを使う
  sed -E 's/[[:space:]]+$//' "$file" > "$report"

  # 1行目の「# 」の後をタイトルにする。なければ元の Issue のタイトルを使う
  followup_title=$(sed -nE '1s/^#[[:space:]]+//p' "$report")
  {
    echo "#${ISSUE_NUMBER} の作業中に、AI が報告した内容です（${origin}）。"
    echo
    sed -E '1{/^#[[:space:]]/d}' "$report"
    echo

    # 見出しが足りなくても、報告を失わないように Issue は作り、足りないことを書く
    missing=""
    while IFS= read -r heading; do
      grep -qxF -- "$heading" "$report" || missing="${missing}「${heading#\#\#\# }」"
    done < <(grep '^### ' .github/followup-issue.md | grep -v '回答欄')
    if [ -n "$missing" ]; then
      # 回答欄の補足として読まれないように、区切り線を入れる
      echo "---"
      echo "> AI が書いた内容に、次の見出しがありませんでした: ${missing}"
      echo
    fi

    # 回答欄がなければ、ここで足す
    if ! grep -qxF '### 回答欄' "$report"; then
      printf '### 回答欄\n\n- [ ] 上の内容のとおりに進める\n- [ ] その他（補足に書く）\n\n補足:\n\n'
    fi

    echo "---"
    echo "**進め方**: 「回答欄」の選択肢にチェックを付けてください（押すだけで保存されます）。条件を足すときは、本文を編集して「補足:」の後に書きます（コメントは AI に渡りません）。その後、右の「Labels」で「Issue_Workflows実行依頼」を付けると実装が始まります。対応しない場合は、この Issue を閉じてください。"
  } > "$body"

  # 1件失敗しても残りを続け、一覧を知らせた後でジョブを失敗にする
  if url=$(gh issue create --title "要確認: ${followup_title:-$title}" --body-file "$body" --label "Issue_確認待ち" --assignee "$GITHUB_REPOSITORY_OWNER"); then
    echo "- ${url}" >> "$followup_list"
  else
    failed=1
    echo "- Issue を作れませんでした: ${followup_title:-$title}（内容は[実行ログ](${run_url})の成果物の followups/$(basename "$file")）" >> "$followup_list"
  fi
done

[ -s "$followup_list" ] || exit 0

if grep -q '^- http' "$followup_list"; then
  echo "確認が必要な点があります。次の Issue で判断し、それぞれの「進め方」に沿って実装を始めてください。"
else
  echo "確認が必要な点がありますが、Issue を作れませんでした。"
fi
if [ "$failed" = 1 ]; then
  echo
  echo "「Issue を作れませんでした」とあるものは、実行ログの成果物にあるファイルを見て、必要なら手で Issue を作ってください。ジョブを再実行すると、Issue が重複したり、push で止まったりします。"
fi
echo
cat "$followup_list"
exit "$failed"
