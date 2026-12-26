# 変えたファイルの一覧（[{filename, status}]）から、人間が確かめるファイルだけを、「<レベル> <パス>」の形で出す。
# レベルは影響の大きさで、中か大。小のファイルは任せてよいので出さない。
# list-files-to-review.sh（PR の判定）と、daily-improve/create-issue.sh（毎日の改善で頼んでよい範囲の確認）が使う。
# 分け方と理由は .github/docs/pr-impact.md

# アプリのテストの場所。アプリの言語で変えるのは、この2つだけ
def app_test_dir: test("^test/");
def app_test: test("^test/.+\\.test\\.ts$");

def level:
  (.status | IN("added", "modified")) as $written
  # 名前を変えると、元の場所のファイルが消える。元の場所はここでは分からないので、大にする。
  # Claude Code は、下のフォルダにある CLAUDE.md と .claude/ も指示として読むので、docs/ の中でも大にする
  | if .status == "renamed" or (.filename | test("(^|/)(CLAUDE(\\.local)?\\.md$|\\.claude/)")) then "大"
    elif .filename | test("^docs/(rules|adr)/") then "中"
    elif $written and (.filename | test("^(docs/.+\\.md|\\.github/docs/.+\\.md|\\.github/status\\.md|README\\.md|SECURITY\\.md)$")) then "小"
    elif $written and (.filename | test("^\\.github/(labels\\.yml|ISSUE_TEMPLATE/[^/]+\\.yml|pull_request_template\\.md|followup-issue\\.md)$")) then "小"
    elif .status == "added" and (.filename | app_test) then "小"
    elif .filename | (app_test_dir or test("^(docs/|\\.github/docs/|\\.github/status\\.md$|README\\.md$|SECURITY\\.md$)")) then "中"
    else "大" end;
.[] | level as $level | select($level != "小") | "\($level) \(.filename)"
