#!/usr/bin/env bash
# Claude のレビューの結果を、PR にコメントとして書く。
#
# 目的
#   Claude に PR へ書き込む権限を渡すと、悪意のある差分を読んだときに、承認や余計な書き込みをさせられるおそれがある。
#   Claude の出力を決まった形に直し、このスクリプトだけが「コメント」として書き込む。承認はしない。
#
# 全体の流れ
#
#   きっかけ: ai-review.yml の publish ジョブ。review ジョブの成果物を受け取った後
#     1. トークンや秘密鍵の形をした文字列があれば、公開せずに止める
#     2. レビューの間に新しい push があれば、書かずに終わる
#     3. 「影響の種類」から重大度を決め、指摘を重大度の順に並べ、決まった見出しの形に直す。書く場所は、指摘の場所で決める
#          - 差分にある行: 行へのコメント
#          - PR で変更したファイルの、差分にない行: ファイル全体へのコメント。1件ずつ返信と解決ができるように、本文と分ける
#          - PR で変更していないファイル: レビューの本文。GitHub では、変更していないファイルにコメントを付けられないため
#     4. レビューの下書きを作り、本文と、行へのコメントを入れる。前の実行の下書きが残っていれば、先に削除する
#     5. 下書きに、ファイル全体へのコメントを1件ずつ足す
#     6. 下書きを「コメント」として1回だけ送信する。送信のたびに自動修正（ai-fix.yml）が動くため、分けて送らない
#   結果: 途中で失敗したら、下書きを削除してから、0 以外の終了コードで終わる
#
# 使い方: bash .github/scripts/ai-review/post-review.sh
# 使う環境変数: GH_TOKEN、GH_REPO、PR_NUMBER、HEAD_SHA、ROUND（自動のレビューの何回目か）、TOTAL（手動の実行も含めた通しの何回目か）、MAX_REVIEWS、MANUAL（手動の実行なら true）、
#               MANUAL_MARKER（手動の実行のレビューの本文の最後に入れる HTML コメント）と、GitHub Actions が用意する GITHUB_* と RUNNER_TEMP
#
# 前提
#   - 本文の見出し「### 差分にない行への指摘」は変えない。ai-fix/select-findings.sh と pr-ready/update-pr-ready.sh が、この文字列で指摘の有無を調べるため
set -euo pipefail

handoff="$RUNNER_TEMP/handoff"
review="$handoff/review.json"

# 差分はすでに公開されているので、Claude が書いたものだけを調べる
status=0
grep -qE 'sk-ant-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9_]{20}|github_pat_[A-Za-z0-9_]{20}|-----BEGIN [A-Z ]*PRIVATE KEY-----' "$review" || status=$?
if [ "$status" != 1 ]; then
  echo "::error::レビューの結果に、トークンや秘密鍵のような文字列が含まれているか、調べられなかったため、中止しました"
  exit 1
fi

if [ "$(gh pr view "$PR_NUMBER" --json headRefOid --jq .headRefOid)" != "$HEAD_SHA" ]; then
  echo "::notice::レビューの間に新しい push があったため、書き込みませんでした。新しい版の CI が終わると、もう一度レビューします"
  exit 0
fi

# ファイル全体へのコメントを付けられるのは、GitHub が PR の変更とみなすファイルだけ。
# changes.diff は名前の変更を削除と追加に分けていて、前の名前も含むので、GitHub の一覧を使う
files="$RUNNER_TEMP/files.txt"
gh api --paginate "repos/${GH_REPO}/pulls/${PR_NUMBER}/files?per_page=100" | jq -s add > "$RUNNER_TEMP/files.json"
jq -r '.[].filename' "$RUNNER_TEMP/files.json" > "$files"

# 行へのコメントを付けられるのは、差分に出ている行（変更後のファイルの行番号）だけ。「パス<タブ>行番号」の一覧にする。
# 名前を変えたファイルは、changes.diff ではすべての行が追加になるので、GitHub の差分（renamed.diff）の行だけを使う
jq -r '.[] | select(.status == "renamed") | "diff --git \n+++ b/\(.filename)\n\(.patch // "")"' "$RUNNER_TEMP/files.json" > "$RUNNER_TEMP/renamed.diff"
lines="$RUNNER_TEMP/lines.txt"
awk '
  /^diff --git / { header = 1; path = ""; next }
  header && /^\+\+\+ / { path = substr($0, 5); sub(/\t$/, "", path); sub(/^b\//, "", path); if (NR == FNR) renamed[path] = 1; skip = (NR != FNR && path in renamed); next }
  /^@@ / { header = 0; split($3, at, ","); line = substr(at[1], 2) + 0; next }
  header { next }
  /^[+ ]/ { if (!skip) print path "\t" line; line++ }
' "$RUNNER_TEMP/renamed.diff" "$handoff/changes.diff" > "$lines"

reviews="repos/${GH_REPO}/pulls/${PR_NUMBER}/reviews"
run_url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
jq -n --slurpfile review "$review" --rawfile lines "$lines" --rawfile files "$files" --arg sha "$HEAD_SHA" --arg run "$run_url" \
  --argjson round "$ROUND" --argjson total "$TOTAL" --argjson max "$MAX_REVIEWS" --argjson manual "$MANUAL" --arg marker "$MANUAL_MARKER" '
  # 「@名前」で無関係の人に通知しないように、間に見えない文字を入れる
  def safe: gsub("(?<a>^|[^A-Za-z0-9_/`.-])@(?<b>[A-Za-z0-9])"; "\(.a)@\u200b\(.b)");
  # Claude が選んだ「影響の種類」から、重大度を決める。種類の説明は ai-review.yml の指示にあり、一覧は README.md にもある
  def severity: {
      "情報漏えい・不正な操作": "high", "確認のすり抜け": "high", "データの消失": "high", "主な機能の停止": "high",
      "条件付きの誤動作": "medium", "誤った案内": "medium", "依頼とのずれ": "medium", "試験の不足": "medium",
      "文書の誤り": "low", "ルール違反": "low"
    }[.] // error("知らない影響の種類: \(.)");
  def level: {high: "High（高）", medium: "Medium（中）", low: "Low（低）"}[.];
  def list: map("- " + (safe | gsub("\\s*\n\\s*"; " ") | gsub("</?details>"; ""))) | join("\n");
  def text: "### \(.severity | level): \(.title | safe)\n\n**影響**: \(.impact)\n\n"
    + "**問題**\n\n\(.problem | safe)\n\n**起きる場面**\n\n\(.scenario | safe)\n\n**直し方**\n\n\(.fix | safe)\n\n"
    # 直す AI は、この項目を作業の範囲と終わりの基準にする（ai-fix.yml の指示）
    + "<details>\n<summary>直す AI への指示（変える場所と、完了の条件）</summary>\n\n"
    + "**変える場所**\n\n\(.targets | list)\n\n**完了の条件**\n\n\(.done | list)\n\n</details>";
  # 行番号を持たない場所に書く指摘には、先頭に場所を書く
  def text_with_place: "`\(.path):\(.line)`\n\n\(text)";
  def set: split("\n") | map(select(. != "") | {(.): true}) | add // {};
  ($lines | set) as $valid
  | ($files | set) as $changed
  | $review[0] as $r
  | {high: 0, medium: 1, low: 2} as $order
  | ($r.findings | map(. + {severity: (.impact | severity)}) | sort_by($order[.severity])) as $sorted
  | [$sorted[:10][] | . + {place: (if $valid["\(.path)\t\(.line)"] then "line" elif $changed[.path] then "file" else "body" end)}] as $findings
  | [$findings[] | select(.place == "body")] as $others
  | {files: [$findings[] | select(.place == "file") | {path, body: text_with_place}], review: {
      commit_id: $sha,
      comments: [$findings[] | select(.place == "line") | {path, line, side: "RIGHT", body: text}],
      body: (
        # 番号は、手動の実行も含めた通しの番号。PR の上に並んだ順番と合うようにする。自動の上限は round で数える
        "## AI レビュー（\($total)回目" + (if $manual then "、手動の実行" else "" end) + "）: "
        + (if ($findings | length) == 0 then "指摘なし" else "指摘 \($findings | length)件" end)
        + "\n\n"
        + (if ($findings | length) > 0 then
            "| 重大度 | 件数 | 内容 |\n| --- | --- | --- |\n"
            + ([("high", "medium", "low") as $s | [$findings[] | select(.severity == $s)] | select(length > 0)
                | "| \($s | level) | \(length) | \(map(.title | safe | gsub("\\|"; "\\|") | gsub("\\s*\n\\s*"; " ")) | join("<br>")) |\n"] | join("")) + "\n"
          else "" end)
        + "\($r.summary | safe)\n"
        + (if ($others | length) > 0 then
            "\n### 差分にない行への指摘\n\n" + ([$others[] | "\(text_with_place)\n"] | join("\n"))
          else "" end)
        + (if ($r.findings | length) > 10 then "\n指摘が10件を超えたため、重要な順に10件だけを書きました。\n" else "" end)
        + "\n---\n`\($sha[:7])` を見た結果です（[実行ログ](\($run))）。承認ではありません。"
        # select-pr.sh は、本文の最後にこの HTML コメントがあるレビューを、自動のレビューの回数から除く
        + (if $manual then
            "手動の実行のため、自動のレビューの回数には数えません。\n\($marker)"
          elif $round >= $max then
            "自動のレビューは、この PR ではこれで終わりです。もう一度見てほしいときは、Actions の「PR - AI review」の「Run workflow」で PR の番号を指定してください。"
          else "" end)
      )
    }}' > "$RUNNER_TEMP/payload.json"

draft=""
delete_draft_on_failure() { # EXIT の trap から呼ぶ。終了コードは変えない
  [ -n "$draft" ] || return 0
  echo "::error::レビューを送信できなかったため、下書きを削除します。もう一度レビューするには、実行ログの「Re-run jobs」でやり直してください"
  gh api --method DELETE "$reviews/$draft" --silent \
    || echo "::error::下書きを削除できませんでした。下書きは kakehashi-reviewer にしか見えません。次に AI レビューが動くと、始めに削除します"
}
trap delete_draft_on_failure EXIT

# 下書きは1つの PR に1つしか作れない。ジョブが強制的に止められて残っていると、この PR のレビューが失敗し続けるので、先に削除する。
# 下書きは、作った本人（kakehashi-reviewer）の一覧にだけ出る
leftovers=$(gh api --paginate "$reviews?per_page=100" | jq -r '.[] | select(.state == "PENDING") | .id')
for id in $leftovers; do gh api --method DELETE "$reviews/$id" --silent; done

# event を付けないと、下書きになる
jq .review "$RUNNER_TEMP/payload.json" > "$RUNNER_TEMP/draft.json"
created=$(gh api --method POST "$reviews" --input "$RUNNER_TEMP/draft.json")
draft=$(jq -er .id <<< "$created")
node=$(jq -er .node_id <<< "$created")

# ファイル全体へのコメントは、下書きを作る REST API では渡せないので、GraphQL で足す
# shellcheck disable=SC2016 # $ で始まるのは GraphQL の変数
query='mutation($review: ID!, $path: String!, $body: String!) {
  addPullRequestReviewThread(input: {pullRequestReviewId: $review, path: $path, body: $body, subjectType: FILE}) { thread { id } }
}'
count=$(jq '.files | length' "$RUNNER_TEMP/payload.json")
for ((i = 0; i < count; i++)); do
  jq --argjson i "$i" --arg node "$node" --arg query "$query" \
    '{query: $query, variables: ({review: $node} + .files[$i])}' "$RUNNER_TEMP/payload.json" > "$RUNNER_TEMP/thread.json"
  # 付けられなかったときに、エラーを返さず thread を null にすることがあるので、番号が返ったことまで確かめる
  if ! gh api graphql --input "$RUNNER_TEMP/thread.json" | jq -e '.data.addPullRequestReviewThread.thread.id' > /dev/null; then
    echo "::error::ファイル全体へのコメントを付けられませんでした: $(jq -r .variables.path "$RUNNER_TEMP/thread.json")"
    exit 1
  fi
done

jq '{event: "COMMENT", body: .review.body}' "$RUNNER_TEMP/payload.json" > "$RUNNER_TEMP/submit.json"
gh api --method POST "$reviews/$draft/events" --input "$RUNNER_TEMP/submit.json" --jq .html_url
draft=""
