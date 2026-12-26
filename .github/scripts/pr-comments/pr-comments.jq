# PR のコメントを、誰が書いたかと、返信が済んだかで見分ける。使う側は jq -L <このフォルダ> で include "pr-comments" と書く。
# 入力は、REST（user.login、user.type）と GraphQL（author.login、author.__typename）のどちらでもよい。
# 知らない人も PR に書けるので、名前だけでなく、人間か bot かも確かめる。

# 人間のアカウントで投稿した Claude の返信は、この書き出しで始まる（CLAUDE.md の「GitHub での名前」）
def by_claude: .body // "" | startswith("Claude Code からの返信です。");

# 「人間」（リポジトリの持ち主）、「AI レビュー」、「返信」（Claude が書いたもの）のどれか。信用しない相手は null
def role($owner):
  (.user // .author // {}) as $who | ($who.type // $who.__typename) as $type | ($who.login // "" | sub("\\[bot\\]$"; "")) as $login
  | if $type == "User" and $login == $owner then (if by_claude then "返信" else "人間" end)
    elif $type == "Bot" and $login == "kakehashi-reviewer" then "AI レビュー"
    elif $type == "Bot" and $login == "kakehashi-ai" then "返信"
    else null end;

# 行への指摘（GraphQL の reviewThreads の1件）のやり取りから、信用する相手が書いたものだけを、役割を付けて並べる
def talk($owner): [.comments.nodes[] | {role: role($owner), body} | select(.role)];
# 行への指摘に、まだ返信していないか。解決済みのものと、Claude が書き始めたものは数えない
def unanswered($owner): (.isResolved | not) and (talk($owner) | length > 0 and .[0].role != "返信" and .[-1].role != "返信");

# 会話欄のコメントの一覧から、返信が済んだ番号を取り出す。$kind は review（レビューの本文）か comment（会話欄のコメント）。
# 返信には、目印の HTML コメントを apply-fix.sh と、手元の Claude Code（CLAUDE.md の「PR の指摘への対応」）が付ける
def answered($owner; $kind): [.[] | select(role($owner) == "返信") | .body // "" | scan("<!-- ai-fix:\($kind)-([0-9]+) -->")[0] | tonumber];
# レビューの本文に、AI レビューの指摘があるか。見出しは ai-review/post-review.sh が書く
def has_findings_in_body: .body // "" | contains("### 差分にない行への指摘");
