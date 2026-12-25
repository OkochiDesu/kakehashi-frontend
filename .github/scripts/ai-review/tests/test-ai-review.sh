#!/usr/bin/env bash
# ai-review/ のスクリプトを試す。
#
# 目的
#   実際の PR で試すと、Claude の利用枠を使い、PR にコメントが残る。
#   何も書き込まずに、対象の選び方とコメントの形が壊れていないかを数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換え、PR の情報とレビューの履歴を用意する
#     2. 場面ごとにスクリプトを動かし、期待する結果と比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-review/tests/test-ai-review.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u
# 「指摘 | post」の post をサブシェルで動かさない。サブシェルでは、check が数えた失敗が消え、最後に成功で終わってしまうため
shopt -s lastpipe

scripts=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GH_REPO=o/r REVIEWER="kakehashi-reviewer[bot]" MAX_REVIEWS=2 MANUAL_MARKER="<!-- ai-review: manual -->" PR_NUMBER=7 WORK="$work" RUNNER_TEMP="$work/tmp"
export GITHUB_OUTPUT="$work/output" GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=1
mkdir -p "$work/bin" "$work/tmp/handoff"
failures=0
# このファイル自体が検査に掛からないように、分けて書く
fake_token="ghp""_aaaaaaaaaaaaaaaaaaaaaaaa"

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。$WORK のファイルを応答として返す。
# レビューの書き込みは、下書きを posted.json、ファイル全体へのコメントを threads.jsonl、送信を submitted.jsonl、順番を calls に残す。
# FAIL に draft、thread、thread-null、submit のどれかを入れると、その書き込みに失敗する
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "pr list"*) jq -s . "$WORK/pr.json" ;;
  "pr view"*--jq*) jq -r .headRefOid "$WORK/pr.json" ;;
  "pr view"*) cat "$WORK/pr.json" ;;
  "issue view"*) echo '{"number":5,"title":"依頼","body":"依頼の本文"}' ;;
  "api --method POST repos/o/r/pulls/7/reviews --input "*)
    echo draft >> "$WORK/calls"; [ "$FAIL" != draft ] || exit 1
    cp "$6" "$WORK/posted.json"; echo '{"id":31,"node_id":"PRR_31"}' ;;
  "api graphql --input "*)
    echo thread >> "$WORK/calls"; [ "$FAIL" != thread ] || exit 1
    if [ "$FAIL" = thread-null ]; then echo '{"data":{"addPullRequestReviewThread":{"thread":null}}}'; exit; fi
    jq -c . "$4" >> "$WORK/threads.jsonl"; echo '{"data":{"addPullRequestReviewThread":{"thread":{"id":"PRRT_1"}}}}' ;;
  "api --method POST repos/o/r/pulls/7/reviews/31/events --input "*)
    echo submit >> "$WORK/calls"; [ "$FAIL" != submit ] || exit 1
    jq -c . "$6" >> "$WORK/submitted.jsonl" ;;
  "api --method DELETE repos/o/r/pulls/7/reviews/"*) echo "delete:${4##*/}" >> "$WORK/calls" ;;
  *"/pulls/7/files?"*) if [ -n "${CHANGED:-}" ]; then echo "[{\"filename\": \"$CHANGED\", \"status\": \"modified\"}]"; exit; fi
    echo '[{"filename":"日本語.txt"},{"filename":"image.png"},{"filename":"new.txt","status":"renamed","previous_filename":"old.txt","patch":"@@ -5,2 +5,2 @@\n e\n-f\n+F"}]' ;;
  *"/reviews?"*) cat "$WORK/reviews.json" ;;
  *"/issues/7/comments?"*) if [ -f "$WORK/issue-comments.json" ]; then cat "$WORK/issue-comments.json"; else echo "[]"; fi ;;
  *"/comments?"*) cat "$WORK/comments.json" ;;
  "api repos/o/r/pulls/7") jq --argjson commits "$COMMITS" '{head: {ref: .headRefName}, body, commits: $commits}' "$WORK/pr.json" ;;
  *"/issues/7/timeline?"*) [ -n "${FAIL_TIMELINE:-}" ] && exit 1; echo "[{\"event\": \"${EVENT:-committed}\"}]" ;;
  "api repos/o/r/pulls/7 --jq .changed_files") if [ -n "${CHANGED:-}" ]; then echo 1; else echo 3; fi ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

pr() { # pr [変える項目（jq の式）]
  jq -n '{number: 7, state: "OPEN", headRefName: "feat/a", headRefOid: "new", baseRefName: "main", isCrossRepository: false, isDraft: false,
    author: {login: "app/kakehashi-ai"}, title: "題", body: "本文", closingIssuesReferences: [{number: 5}]}' | jq "${1:-.}" > "$work/pr.json"
}
reviews() { # reviews <レビュー役が見た版...>。「版:manual」は手動の実行のレビュー、「版:quoted」は本文の途中に MANUAL_MARKER の HTML コメントを書き写したレビュー
  printf '%s\n' "$@" | jq -R 'select(. != "") | split(":") | {user: {login: "kakehashi-reviewer[bot]"}, commit_id: .[0],
    body: ("本文" + (if .[1] == "manual" then "\n" + env.MANUAL_MARKER elif .[1] == "quoted" then "\n" + env.MANUAL_MARKER + "\n見た結果です" else "" end))}' | jq -s '. + [{user: {login: "owner"}, commit_id: "new"}]' > "$work/reviews.json"
}

echo "--- レビューする PR を選ぶ"
selected() { # selected <説明> <期待する出力（空白区切り）> [きっかけ]
  : > "$GITHUB_OUTPUT"
  COMMITS="${COMMITS:-3}" HEAD_BRANCH=feat/a HEAD_SHA=new GITHUB_EVENT_NAME="${3:-workflow_run}" bash "$scripts/select-pr.sh" > "$work/out" 2>&1
  check "$1" "0 $2" "$? $(paste -sd' ' "$GITHUB_OUTPUT")"
}
go() { echo "go=true pr=7 sha=new round=$1 total=${2:-$1}"; } # go <自動の何回目か> [通しの何回目か]
pr; reviews; selected "初めての PR はレビューする" "$(go 1)"
reviews old; selected "新しい版は、2回目のレビューをする" "$(go 2)"
reviews new; selected "同じ版は、もう一度見ない" go=false
reviews a b; selected "上限に達したら見ない" go=false
selected "手動なら、上限を超えても見る" "$(go 3)" workflow_dispatch
reviews a b:manual; selected "手動の実行のレビューは、自動の回数に数えない" "$(go 2 3)"
selected "手動の実行では、通しの番号に、自動と手動の両方を数える" "$(go 2 3)" workflow_dispatch
reviews a b:quoted; selected "本文の途中に MANUAL_MARKER があるだけなら、自動の回数に数える" go=false
reviews new:manual; selected "手動の実行で見た版も、自動ではもう一度見ない" go=false
reviews; pr '.headRefOid = "newer"'; selected "CI の後に push があれば見ない" go=false
pr '.isDraft = true'; selected "下書きは見ない" go=false
pr '.baseRefName = "other"'; selected "main 向けでなければ見ない" go=false
pr '.isCrossRepository = true'; selected "fork の PR は見ない" go=false
selected "手動でも、fork の PR は見ない" go=false workflow_dispatch
pr '.author.login = "app/dependabot"'; selected "Dependabot の PR は見ない" go=false
pr '.state = "MERGED"'; selected "手動でも、閉じた PR は見ない" go=false workflow_dispatch
first='.headRefName = "ai/issue-5-1" | .body = "本文\n\n## 別の Claude によるレビュー\n\n1回行いました"'
pr "$first"; : > "$GITHUB_OUTPUT"; COMMITS=1 HEAD_BRANCH=feat/a HEAD_SHA=new GITHUB_EVENT_NAME=workflow_run bash "$scripts/select-pr.sh" > /dev/null 2>&1
check "自動実装が作ったばかりの PR は見ない" "0 go=false pr=7 notice<<NOTICE_END" "$? $(head -n 3 "$GITHUB_OUTPUT" | paste -sd' ')"
check "確かめる見出しが、自動実装の指示にある" 1 "$(grep -c '要約の「別の Claude によるレビュー」には' "$scripts/../../workflows/ai-implement.yml")"
check "自動実装が作ったばかりの PR では、PR に書く理由と、確かめた版と実行ログを出す" "1/1/NOTICE_END" "$(grep -c '別の Claude によるレビュー' "$GITHUB_OUTPUT")/$(grep -cF '確かめた版: `new`（[実行ログ](https://github.com/o/r/actions/runs/1)）' "$GITHUB_OUTPUT")/$(tail -n 1 "$GITHUB_OUTPUT")"
CHANGED=docs/a.md COMMITS=1 selected "自動実装が作ったばかりでも、人間が確かめるファイルがなければ見る" "$(go 1)"
COMMITS=2 selected "自動実装の PR も、直した後は見る" "$(go 1)"
EVENT=head_ref_force_pushed COMMITS=1 selected "コミットを作り直して1つのままにした版は見る" "$(go 1)"
FAIL_TIMELINE=1 COMMITS=1 selected "履歴を読み取れなければ見る" "$(go 1)"
pr "$first"' | .body = "> 要約を書かずに終わりました。別の Claude によるレビューの結果も確かめられません"'; COMMITS=1 selected "作る前のレビューの結果がない PR は見る" "$(go 1)"
pr "$first"' | .headRefName = "feat/a"'; COMMITS=1 selected "自動実装のブランチでなければ、見出しがあっても見る" "$(go 1)"

echo "--- 材料を集める"
export GITHUB_EVENT_NAME=workflow_run
mkdir "$work/repo" && cd "$work/repo" || exit 1
git init -q -b main pr
git -C pr remote add origin "$work/none"
printf 'a\nb\nc\n' > pr/日本語.txt; echo x > pr/removed.txt
git -C pr add -A; git -C pr commit -qm base; git -C pr update-ref refs/remotes/origin/main HEAD
printf 'a\nB\nc\nd\n' > pr/日本語.txt; git -C pr rm -q removed.txt; git -C pr commit -qam first; first=$(git -C pr rev-parse HEAD)
echo e >> pr/日本語.txt; git -C pr commit -qam second; second=$(git -C pr rev-parse HEAD)
pr; reviews; echo '[]' > "$work/comments.json"
HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "初回: 成功し、前回の材料は作らない" "0/changes.diff request.md" "$?/$(cd .ai/review && echo *)"
check "依頼に、閉じる Issue の本文も含む" 1 "$(grep -c 依頼の本文 .ai/review/request.md)"
check "差分に、日本語のファイル名と削除を含む" 2 "$(grep -cE '^\+\+\+ (b/日本語.txt|/dev/null)' .ai/review/changes.diff)"
# o は GH_REPO の持ち主。持ち主の頼みだけを依頼に含める
echo '[{"user":{"login":"o"},"body":"1行を足して"},{"user":{"login":"o"},"body":"Claude Code からの返信です。足しました"},{"user":{"login":"x"},"body":"ほかの人の頼み"}]' > "$work/issue-comments.json"
echo '[{"id":3,"path":"a","line":1,"user":{"login":"o"},"body":"ここも直して"}]' > "$work/comments.json"
jq '. + [{"user":{"login":"o"},"body":"本文で頼む"},{"user":{"login":"x"},"body":"ほかの人の本文"}]' "$work/reviews.json" > "$work/r.json" && mv "$work/r.json" "$work/reviews.json"
rm -r .ai; HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "持ち主が会話欄と行へのコメントで頼んだことを、依頼に含める" "2/1" "$(grep -cE '^(1行を足して|ここも直して)$' .ai/review/request.md)/$(grep -c '^## a:1$' .ai/review/request.md)"
check "ほかの人の頼みと、Claude の返信は含めない" 0 "$(grep -cE 'ほかの人の頼み|足しました|ほかの人の本文' .ai/review/request.md)"
check "持ち主がレビューの本文で頼んだことも、依頼に含める" "1/1" "$(grep -c '^本文で頼む$' .ai/review/request.md)/$(grep -c '^## レビューの本文$' .ai/review/request.md)"
reviews
rm -f "$work/issue-comments.json"; echo '[]' > "$work/comments.json"; rm -r .ai; HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "頼みがなければ、見出しも書かない" 0 "$(grep -c "持ち主がこの PR で頼んだこと" .ai/review/request.md)"
reviews "$first"
echo '[{"id":1,"path":"a","line":2,"user":{"login":"r"},"body":"前の指摘"},{"id":2,"in_reply_to_id":1,"path":"a","user":{"login":"i"},"body":"直しました"}]' > "$work/comments.json"
HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "2回目: 前回の後の差分だけを書く" "+e" "$(grep '^+[^+]' .ai/review/since-last-review.diff)"
check "2回目: 前の指摘と返信を書く" 2 "$(grep -cE '前の指摘|直しました' .ai/review/previous.md)"
rm -r .ai
GITHUB_EVENT_NAME=workflow_dispatch HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "手動: 前の指摘は渡し、前回の後の差分は渡さない" "0/changes.diff previous.md request.md" "$?/$(cd .ai/review && echo *)"
rm -r .ai; mv "$work/comments.json" "$work/c.bak"; echo "[]" > "$work/comments.json"
HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "前の指摘が0件だったことを伝える" 1 "$(grep -c 指摘がありませんでした .ai/review/previous.md)"
mv "$work/c.bak" "$work/comments.json"
rm -r .ai; reviews 0000000000000000000000000000000000000000
HEAD_SHA="$second" bash "$scripts/collect-pr.sh" > /dev/null 2>&1
check "前の版が残っていなくても続ける" "0/なし" "$?/$([ -e .ai/review/since-last-review.diff ] && echo あり || echo なし)"

echo "--- コメントを書く"
finding() { # finding <行> [問題] [影響の種類] [ファイル]
  jq -n --argjson line "$1" --arg body "${2:-本文}" --arg impact "${3:-主な機能の停止}" --arg path "${4:-日本語.txt}" \
    '{path: $path, line: $line, impact: $impact, title: "題\($line)", problem: $body, scenario: "場面", fix: "直す", targets: ["a.txt: 変える", "b.txt: 試す"], done: ["0 になる"]}'
}
post() { # post <説明> <期待する終了コード> : 標準入力の指摘を書き込む
  jq -s '{summary: "まとめ", findings: .}' > "$work/tmp/handoff/review.json"
  rm -f "$work/posted.json" "$work/threads.jsonl" "$work/submitted.jsonl" "$work/calls"
  local round="${ROUND:-1}"
  HEAD_SHA=new ROUND="$round" TOTAL="${TOTAL:-$round}" MANUAL="${MANUAL:-false}" FAIL="${FAIL:-}" bash "$scripts/post-review.sh" > "$work/out" 2>&1
  check "$1" "$2" "$?"
}
posted() { jq -r "$1" "$work/posted.json" 2> /dev/null || echo なし; }
threads() { if [ -e "$work/threads.jsonl" ]; then jq -rs "$1" "$work/threads.jsonl"; else echo なし; fi; }
submitted() { if [ -e "$work/submitted.jsonl" ]; then jq -rs "$1" "$work/submitted.jsonl"; else echo なし; fi; }
calls() { paste -sd' ' "$work/calls"; }
pr; reviews
{ finding 2; finding 3; finding 99; finding 5 本文 主な機能の停止 image.png; finding 7 本文 主な機能の停止 other.txt; } | post "差分にある行とない行が混ざっていても書き込む" 0
check "差分にある行だけを、行へのコメントにする" "2,3" "$(posted '[.comments[].line] | map(tostring) | join(",")')"
check "変更したファイルの差分にない行への指摘は、ファイル全体へのコメントにし、行番号を書く" '日本語.txt/`日本語.txt:99`,image.png/`image.png:5`' "$(threads 'map(.variables | .path + "/" + (.body | split("\n")[0])) | join(",")')"
check "ファイル全体へのコメントを、作った下書きに足す" "2/PRR_31" "$(threads '"\(map(select(.query | contains("subjectType: FILE"))) | length)/\(map(.variables.review) | unique | join(","))"')"
check "ファイル全体へのコメントにも、重大度と問題を書く" true "$(threads '.[0].variables.body | contains("### High（高）: 題99") and contains("**問題**\n\n本文")')"
check "変更していないファイルへの指摘だけを、本文に書く" '1/`other.txt:7`' "$(posted '.body | split("### 差分にない行への指摘\n\n") | "\(length - 1)/\(.[1])"' | head -n 1)"
check "ほかの指摘は、本文に書き写さない" false "$(posted '.body | contains("日本語.txt:") or contains("image.png:")')"
check "まとめの件数には、すべての場所の指摘を数える" "## AI レビュー（1回目）: 指摘 5件" "$(posted '.body | split("\n")[0]')"
check "event のない下書きを作り、コメントを足してから、1回だけ送信する" "null/new/draft thread thread submit" "$(posted '"\(.event)/\(.commit_id)"')/$(calls)"
check "承認ではなく、コメントとして、下書きと同じ本文で送信する" "COMMENT/true" "$(submitted '.[0].event')/$([ "$(submitted '.[0].body')" = "$(posted .body)" ] && echo true || echo false)"
check "1回目には、終わりの案内を書かない" false "$(posted '.body | contains("これで終わりです")')"
finding 99 | post "変更したファイルの、差分にない行への指摘だけでも書き込む" 0
check "本文に「差分にない行への指摘」の見出しを出さない" "false/draft thread submit" "$(posted '.body | contains("### 差分にない行への指摘")')/$(calls)"
finding 2 | post "差分にある行への指摘だけでも書き込む" 0
check "行へのコメントだけを書き、1回だけ送信する" "1/false/draft submit" "$(posted '"\(.comments | length)/\(.body | contains("### 差分にない行への指摘"))"')/$(calls)"
for step in thread thread-null submit; do
  finding 99 | FAIL=$step post "書き込みに失敗したら止める（$step）" 1
  check "下書きを削除し、送信しない（$step）" "なし/delete:31" "$(submitted length)/$(tail -n 1 "$work/calls")"
done
finding 99 | FAIL=draft post "下書きを作れなければ止める" 1
check "下書きがなければ、何も削除しない" draft "$(calls)"
cp "$work/tmp/handoff/changes.diff" "$work/changes.bak"
# collect-pr.sh の差分では、名前を変えたファイルは、すべての行が追加になる
printf 'diff --git a/new.txt b/new.txt\n--- /dev/null\n+++ b/new.txt\n@@ -0,0 +1,6 @@\n+a\n+b\n+c\n+d\n+e\n+F\n' >> "$work/tmp/handoff/changes.diff"
{ finding 2; finding 1 本文 主な機能の停止 new.txt; finding 6 本文 主な機能の停止 new.txt; finding 1 本文 主な機能の停止 old.txt; } | post "名前を変えたファイルへの指摘も書き込む" 0
check "GitHub の差分にある行だけを、行へのコメントにする" "日本語.txt:2,new.txt:6" "$(posted '[.comments[] | "\(.path):\(.line)"] | join(",")')"
check "変えていない行への指摘はファイル全体へのコメントにし、前の名前への指摘は本文に書く" "new.txt/true" "$(threads 'map(.variables.path) | join(",")')/$(posted '.body | contains("`old.txt:1`")')"
mv "$work/changes.bak" "$work/tmp/handoff/changes.diff"
jq '. + [{id: 30, state: "PENDING", user: {login: "kakehashi-reviewer[bot]"}}]' "$work/reviews.json" > "$work/r.json" && mv "$work/r.json" "$work/reviews.json"
finding 2 | post "前の実行の下書きが残っていても書き込む" 0
check "残っていた下書きだけを、先に削除する" "delete:30 draft submit" "$(calls)"
reviews
{ finding 3 x ルール違反; finding 2 x 条件付きの誤動作; finding 3 x 確認のすり抜け; } | post "重大度が混ざっていても書き込む" 0
check "重大度の高い順に並べ、見出しに書く" "### High（高）: 題3,### Medium（中）: 題2,### Low（低）: 題3" "$(posted '[.comments[].body | split("\n")[0]] | join(",")')"
check "まとめに、重大度ごとの件数を書く" "| High（高） | 1 | 題3 |,| Medium（中） | 1 | 題2 |,| Low（低） | 1 | 題3 |" "$(posted .body | grep -E '^\| (High|Medium|Low)' | paste -sd,)"
check "変える場所と完了の条件を、直す AI 向けに書く" "- a.txt: 変える,- b.txt: 試す,- 0 になる" "$(posted '.comments[0].body' | grep '^- ' | paste -sd,)"
finding 2 x 知らない種類 | post "決めていない影響の種類があれば止める" 5
enum=$(sed -n 's/.*"impact":{"enum":\(\[[^]]*\]\).*/\1/p' "$scripts/../../workflows/ai-review.yml")
for impact in $(jq -r '.[]' <<< "$enum"); do finding 2 x "$impact"; done | post "ワークフローの「影響の種類」をすべて扱える" 0
check "種類は10個で、High が4、Medium が4、Low が2" "10/4,4,2" "$(jq length <<< "$enum")/$(posted .body | sed -nE 's/^\| (High|Medium|Low)[^|]*\| ([0-9]+) .*/\2/p' | paste -sd,)"
missing=$(while IFS= read -r impact; do grep -qF "| $impact |" "$scripts/../../../docs/workflows/ai-review.md" || echo "$impact"; done < <(jq -r '.[]' <<< "$enum"))
check "説明の表にも、すべての種類がある" "" "$missing"
: | ROUND=2 TOTAL=3 post "指摘がなくても書き込む" 0
check "自動のレビューの見出しにも、手動を含めた通しの番号を書く" "## AI レビュー（3回目）: 指摘なし" "$(posted '.body | split("\n")[0]')"
check "指摘がなければ、コメントを付けずに、1回だけ送信する" "0/draft submit" "$(posted '.comments | length')/$(calls)"
check "指摘なしと、自動レビューの終わりを知らせる" true "$(posted '.body | contains("指摘なし") and contains("これで終わりです")')"
: | ROUND=2 TOTAL=3 MANUAL=true post "手動の実行の結果を書き込む" 0
check "通しの番号と、手動の実行と分かる見出しと MANUAL_MARKER を書き、終わりの案内は書かない" "## AI レビュー（3回目、手動の実行）: 指摘なし/true/false" "$(posted '(.body | split("\n")[0]) + "/" + (.body | contains(env.MANUAL_MARKER) | tostring) + "/" + (.body | contains("これで終わりです") | tostring)')"
for i in $(seq 12); do finding 2 "$i"; done | post "12件" 0
check "指摘が何件でも、送信は1回だけにする" "draft submit" "$(calls)"
check "10件で止め、残りがあることを知らせる" "10/true" "$(posted '(.comments | length | tostring) + "/" + (.body | contains("10件を超えた") | tostring)')"
finding 2 '@someone が actions/checkout@v7 を使う' | post "@ を含む指摘" 0
check "人への通知だけを止め、版の書き方は変えない" "true/true" "$(posted '.comments[0].body | (contains("@someone") | not | tostring) + "/" + (contains("checkout@v7") | tostring)')"
finding 2 "$fake_token" | post "トークンの形があれば止める" 1
check "止めたときは、何も書き込まない" なし "$([ -e "$work/calls" ] && echo あり || echo なし)"
pr '.headRefOid = "newer"'; finding 2 | post "新しい push があれば、書かずに終わる" 0
check "古い版の指摘は書き込まない" なし "$([ -e "$work/calls" ] && echo あり || echo なし)"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
