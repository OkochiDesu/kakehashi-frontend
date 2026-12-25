# PR の1件を、評価に使う数字にまとめる。collect-metrics.sh が呼び出す。
# 入力: GraphQL で読んだ PR。引数: $ci（CI の実行の一覧）、$usage（使用量の一覧）、$owner（リポジトリの持ち主）
# 数え方を変えるときは、.github/docs/record-metrics.md の表も直す

def login: .author.login // "";
# 人間のアカウントで投稿した Claude の返信は、この書き出しで始まる（CLAUDE.md の「GitHub での名前」）
def by_claude: .body // "" | startswith("Claude Code からの返信です。");
def human: login == $owner and (by_claude | not) and (.body // "" | test("\\S"));
def ai: login == "kakehashi-ai" or (login == $owner and by_claude);
# 直したときの返信には、必ずコミットを書く（CLAUDE.md の「PR の指摘への対応」と apply-fix.sh）
def fixed: ai and (.body // "" | test("[（(][0-9a-f]{7,40}[）)]") and (test("^(\\[[^\n]*への返信です。\n+)?\\*{0,2}(対応しません|対応していません|確認させて|ファイルの変更はありません)") | not));
def asked: login == "kakehashi-ai" and (.body // "" | contains("**確認させてください。**"));
def hours($from; $to): (($to | fromdate) - ($from | fromdate)) / 360 | round / 10;

. as $pr
| [.comments.nodes[] | select(ai)] as $replies
# 人間のコメントごとに、その後で AI がファイルを変えたか
| [
    (.reviewThreads.nodes[].comments.nodes | . as $talk
      | ([range(0; length) | select($talk[.] | human)] | first) as $at | select($at != null)
      | any($talk[$at + 1:][]; fixed)),
    (.reviews.nodes[] | select(human and .state != "APPROVED") | "<!-- ai-fix:review-\(.databaseId) -->" as $mark
      | any($replies[]; fixed and (.body | contains($mark)))),
    (.comments.nodes[] | select(human) | "<!-- ai-fix:comment-\(.databaseId) -->" as $mark
      | any($replies[]; fixed and (.body | contains($mark))))
  ] as $talks
| (if .headRefName | test("^ai/issue-") then "auto" else "local" end) as $made_by
| (.closingIssuesReferences.nodes[0] // null) as $issue
| ([$ci[0].workflow_runs[] | select(.created_at >= $pr.createdAt and (.conclusion | IN("success", "failure", "timed_out", "startup_failure")))]
    | sort_by(.created_at) | first | .conclusion // null) as $first_ci
| {
    pr: .number,
    issue: $issue.number,
    made_by: $made_by,
    started_at: (if $made_by == "auto" and $issue then $issue.createdAt else .createdAt end),
    created_at: .createdAt,
    merged_at: .mergedAt,
    human_findings: ([$talks[] | select(.)] | length),
    human_questions: ([$talks[] | select(. | not)] | length),
    ai_findings: ([.reviewThreads.nodes[].comments.nodes[0] | select(. != null and login == "kakehashi-reviewer")] | length),
    first_ci_passed: (if $first_ci == null then null else $first_ci == "success" end),
    # pr-ready/update-pr-ready.sh が付けたラベル。人間がコメントすると確認待ちに変わるので、最後のラベルでは判定の外れが分からない。
    # 一度でも確認不要と判定したら false にする（自動でマージするなら、その時点でマージしていたため）。判定がなければ null。
    # 「PR_確認不要」がなかったころに自動でマージした PR は、「PR_自動マージ」で見分ける
    judged_human_review_needed: ([.timelineItems.nodes[]?.label.name] | if index("PR_確認不要") or index("PR_自動マージ") then false elif index("PR_確認待ち") then true else null end),
    # 手元の Claude のコミットには Co-Authored-By が付く。付いていない2つ目以降が、自動修正の push
    fix_pushes: ([.commits.nodes[1:][].commit | select(.author.user.login == "kakehashi-ai[bot]" or .author.name == "kakehashi-ai[bot]")
      | select(.parents.totalCount == 1 and (.message | contains("Co-Authored-By: Claude") | not))] | length),
    ai_questions: ([.comments.nodes[], .reviewThreads.nodes[].comments.nodes[] | select(asked)] | length),
    # 人間が直したものと、自動実装の PR を手元の Claude が直したもの
    manual_commits: ([.commits.nodes[].commit | select(.parents.totalCount == 1)
      | select(.author.user.login == $owner or ($made_by == "auto" and (.message | contains("Co-Authored-By: Claude"))))] | length),
    usage: ($usage | sort_by(.finished_at))
  }
| .hours = hours(.started_at; .merged_at)
| .cost_usd = (if .usage == [] then null else [.usage[].cost_usd] | add end)
