#!/usr/bin/env bash
# project-map/ のスクリプトを試す。
#
# 目的
#   地図は人間が見直さずに公開されるので、矢印が抜けたり、古い名前が残ったりしても気づきにくい。
#   ファイルの名前を変えた PR の中で、地図が作れなくなることと、手書きの部分の直し忘れを見つける。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. このリポジトリの地図を作り、作れることと、呼び出し元の矢印と行番号が、実際のファイルと合うことを確かめる
#     2. 小さなリポジトリを一時フォルダに作り、アーキテクチャの層、import、食い違いの検出を試す
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/project-map/tests/test-project-map.sh
#
# 前提
#   - 一時フォルダの中だけに書き、GitHub には何も書き込まない。main の保護の設定は、偽の gh が返す
#   - yq がなければ、mise で入れて動かす
set -u

yq --version > /dev/null 2>&1 || exec mise x yq@latest -- bash "$0"

scripts=$(cd "$(dirname "$0")/.." && pwd)
root=$(cd "$scripts/../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GH_REPO=o/r
failures=0

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}
map() { # map <出力先> <jq の式> : 地図に埋め込んだデータを読む
  sed -n '/<script id="data"/,/<\/script>/p' "$1/index.html" | sed '1d;$d' | jq -r "$2"
}
edge() { # edge <出力先> <から> <へ> : 矢印のラベルを出す。矢印がなければ「なし」
  map "$1" "[.edges[] | select(.from == \"$2\" and .to == \"$3\") | .label][0] // \"なし\""
}

mkdir -p "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  # 保護を「検査」と「承認」の2つに分けたリポジトリ
  "api repos/o/r/rules/branches/main")
    echo '[{"type":"deletion"},{"type":"pull_request","parameters":{"required_approving_review_count":0,"required_review_thread_resolution":true}},
      {"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"check"}]}},
      {"type":"pull_request","parameters":{"required_approving_review_count":1,"required_review_thread_resolution":false}}]' ;;
  "api repos/o/broken/rules/branches/main") exit 1 ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

# 1. このリポジトリ
real="$work/real"
if (cd "$root" && bash "$scripts/build-map.sh" "$real" > "$work/out" 2>&1); then
  check "このリポジトリの地図を作れる" 0 0
  w=.github/workflows s=.github/scripts
  check "ワークフローから、呼び出すシェルへ、ジョブの名前付きで矢印を引く" select "$(edge "$real" $w/ai-fix.yml $s/ai-fix/select-findings.sh)"
  check "Claude が動いた後に取り直すシェルにも、矢印を引く" fix "$(edge "$real" $w/ai-fix.yml $s/claude-output/check-handoff.sh)"
  check "workflow_run を、ワークフローの間の矢印にする" "実行後に起動" "$(edge "$real" $w/ci.yml $w/ai-review.yml)"
  check "開始時に動く workflow_run（types が requested だけ）は、ラベルを分ける" "開始時に起動" "$(edge "$real" $w/ci.yml $w/pr-conflict-scan.yml)"
  check "repository_dispatch を、ワークフローの間の矢印にする" "依頼" "$(edge "$real" $w/pr-conflict-scan.yml $w/ai-resolve-conflict.yml)"
  check "マージに必須の検査へ、main の保護から矢印を引く" "成功が必須" "$(edge "$real" main-rule $w/ci.yml)"
  check "保護が2つに分かれていても、承認の数と指摘の解決を出す" "1人 すべて解決するまでマージできない" "$(map "$real" '[.nodes[] | select(.id == "main-rule") | .facts[1:][][1]] | join(" ")')"
  check "同じフォルダのシェルを、名前だけで呼ぶときも、矢印を引く" 使う "$(edge "$real" $s/ai-implement/confirm-start.sh $s/ai-implement/set-status.sh)"
  check "ほかのフォルダのシェルを呼ぶときも、矢印を引く" 使う "$(edge "$real" $s/codeql-issues/sync-issues.sh $s/ai-implement/set-status.sh)"
  check "sh ではない道具（awk、jq）にも、矢印を引く" "使う 使う" "$(edge "$real" .claude/hooks/require-gh-ai.sh .claude/hooks/strip-text.awk) $(edge "$real" $s/project-map/build-map.sh $s/project-map/collect.jq)"
  check "jq の include にも、矢印を引く" "使う 使う" "$(edge "$real" $s/record-metrics/summarize-pr.jq $s/pr-comments/pr-comments.jq) $(edge "$real" $s/ai-fix/select-findings.sh $s/pr-comments/pr-comments.jq)"
  # setup-repository.sh は、管理者が手元で実行するので、呼び出し元がない
  check "シェルと hook には、すべて呼び出し元がある（ないときは、つながりの読み取り漏れか、使われていないファイル）" "" \
    "$(map "$real" '[.edges[].to] as $called | [.nodes[] | .id | select(test("^\\.github/(scripts|actions)/|^\\.claude/(hooks|scripts)/") and . != ".github/scripts/setup-repository/setup-repository.sh") | select(. as $id | $called | index($id) | not)] | join(",")')"
  line=$(grep -n '^ *run: bash .github/scripts/ai-fix/select-findings.sh' "$root/$w/ai-fix.yml" | cut -d: -f1)
  check "呼び出している行の番号を出す" "$line" "$(map "$real" ".nodes[] | select(.id == \"$s/ai-fix/select-findings.sh\") | .refs[] | select(.kind == \"code\" and .path == \"$w/ai-fix.yml\") | .line")"
  check "試験、コメント、文書の中の名前を、呼び出しと分ける" "comment,doc,test" \
    "$(map "$real" "[.nodes[] | select(.id == \"$s/ai-fix/select-findings.sh\") | .refs[].kind | select(. != \"code\")] | unique | join(\",\")")"
  check "名前の一部が同じだけのファイル（gh-ai.sh と require-gh-ai.sh）を、混ぜない" "" \
    "$(map "$real" '[.nodes[] | select(.id == ".claude/scripts/gh-ai.sh") | .refs[] | select(.path == ".claude/settings.json")] | map(.text) | join(",")')"
  refs() { # refs <部品> <名前が書かれているファイル> : 書かれている行の番号を出す
    map "$real" "[.nodes[] | select(.id == \"$1\") | .refs[] | select(.path == \"$2\") | .line] | join(\",\")"
  }
  line_of() { grep -nF "$1" "$root/$2" | cut -d: -f1 | paste -sd, -; } # line_of <文字列> <ファイル>
  t=$s/config-files/tests/test-config-files.sh
  check ".claude/rules/ の名前が書かれた行を、docs/rules/ の同じ名前の文書に出さない" "/$(line_of .claude/rules/workflow.md $t)" \
    "$(refs docs/rules/workflow.md $t)/$(refs .claude/rules/workflow.md $t)"
  check "docs/rules/ の名前が書かれた行を、.claude/rules/ の同じ名前の文書に出さない" "/$(line_of ../rules/shell-script.md docs/map/README.md)" \
    "$(refs .claude/rules/shell-script.md docs/map/README.md)/$(refs docs/rules/shell-script.md docs/map/README.md)"
  check ".claude/rules/ の文書から、同じ名前の docs/rules/ の文書へ、矢印を引く" 使う "$(edge "$real" .claude/rules/shell-script.md docs/rules/shell-script.md)"
  check "すべてのワークフローを載せる" "$(cd "$root" && git ls-files "$w/*.yml" | wc -l)" "$(map "$real" '[.nodes[] | select(.region | startswith("wf-"))] | length')"
  # ワークフローを足したときに、流れの図への書き忘れに気づけるようにする。失敗したら、出た名前を docs/map/extra.json の routes に足す
  check "すべてのワークフローが、流れ（docs/map/extra.json の routes）のどれかに出る" "" \
    "$(map "$real" '[.routes[].steps[].at] as $at | [.nodes[] | select(.region | startswith("wf-")) | .id | select(. as $id | $at | index($id) | not)] | join(",")')"
  check "ワークフローとシェルには、すべて説明がある" "" \
    "$(map "$real" '[.nodes[] | select((.region | startswith("wf-") or . == "scripts") and ((.summary // "") == "")) | .id] | join(",")')"
  # 地図に載らないファイルに気づけるようにする。失敗したら、collect.jq の「ファイルから作る点」に足すか、載せない理由を確かめて下の一覧に足す
  # 載せないもの: 試験（部品の説明に出る）、フォルダの目次、ADR（部品の説明に出る）、この地図、精度テストの問題、スキルの付属の文書、道具が作るファイル、画像など
  # アプリのコード（app/、test/、server/、shared/）も除く。CSS や補助のファイルを足すだけの PR が、.github/ の変更なしでは通らなくなるため
  skip='/tests/|README\.md$|^docs/adr/|^docs/map/|/cases/|^\.claude/skills/[^/]+/(template\.md|LICENSE|references/)|^\.git(attributes|ignore)$|devcontainer-lock\.json$|^pnpm-lock\.yaml$|^public/|^(app|test|server|shared)/'
  check "Git に登録したファイルは、載せないと決めたもの以外、すべて地図に出る" "" \
    "$(comm -23 <(cd "$root" && git ls-files | grep -vE "$skip" | LC_ALL=C sort) <(map "$real" '.nodes[].path // empty' | LC_ALL=C sort) | paste -sd,)"
  # app/ と test/ の下は除く。毎日の改善は、docs/map/extra.json を変えずにテストを足すため
  check "鍵の置き場所、変数、ビルドの設定にも、すべて説明がある" "" "$(map "$real" '[.nodes[] | select((.id | test("^(app|test)/") | not) and ((.summary // "") == "")) | .id] | join(",")')"
  check "すべてのワークフローの説明の文書が、ワークフローに結び付く" "" "$(map "$real" '[.nodes[] | select((.id | startswith(".github/docs/")) and .explains == []) | .id] | join(",")')"
  check "Issue と PR のラベルが、すべて流れのどれかに出る" "" "$(map "$real" '[.routes[].steps[].labels[]?] as $shown | [.labels[] | select(.kind != "") | .name | select(. as $n | $shown | index($n) | not)] | join(",")')"
  check "すべての流れに、全体の図から進める" "" "$(map "$real" '[.overview | .main[], .loops[] | .route] as $shown | [.routes[].title | select(. as $t | $shown | index($t) | not)] | join(",")')"
  # 状態のラベルの意味は status.md の表から、移り変わりは図から読む。書き方が変わって読めなくなると、画面から黙って消える
  check "状態のラベルに、すべて「次に行うこと」と、前の状態がある" "" \
    "$(map "$real" '[.labels[] | select(.kind != "" and (.name | test("_影響|毎日の改善") | not)) | select(.next == "" or .before == []) | .name] | join(",")')"
  check "誰の番かを、「次に行うこと」から決める" "human wait wait done" \
    "$(map "$real" '[("PR_確認待ち", "PR_AIレビュー中", "PR_確認不要", "PR_自動マージ") as $n | .labels[] | select(.name == $n) | .turn] | join(" ")')"
  check "図の別名を、ラベルの名前に直す" "人間が承認してマージ" "$(map "$real" '.labels[] | select(.name == "PR_確認待ち") | .after[] | select(.name == "PR_人間マージ") | .why')"
  check "ラベルの名前が書かれている部品を出す" "true" "$(map "$real" '.labels[] | select(.name == "Issue_作成中") | .parts | index(".github/workflows/label-new-issue.yml") != null')"
  check "Dependabot が付けるラベルは、同じ言葉を別の意味で使う部品と結び付けない" "[] []" \
    "$(map "$real" '[(.labels[] | select(.name == "dependencies") | .parts), (.nodes[] | select(.id == ".github/actions/setup-toolchain/action.yml") | .labels) | tostring] | join(" ")')"
else
  cat "$work/out"
  check "このリポジトリの地図を作れる" 0 1
fi
(cd "$root" && GH_REPO=o/broken bash "$scripts/build-map.sh" "$work/broken" > "$work/out" 2>&1)
check "main の保護の中身を読めなくても、地図を作る" 0 "$?"
check "読めなかったときは、必須の検査の矢印だけを省く" "なし" "$(edge "$work/broken" main-rule .github/workflows/ci.yml)"

# 2. 小さなリポジトリ
mini="$work/mini" app=app/features
mkdir -p "$mini/docs/map" "$mini/.github/workflows" "$mini/$app/domain" "$mini/$app/web"
cp "$root/docs/map/index.html" "$mini/docs/map/"
printf '# </script> を含む説明。\nname: One\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps: [{run: "true"}]\n' > "$mini/.github/workflows/one.yml"
printf '{"dependencies":{"nuxt":"^4.0.0"}}\n' > "$mini/package.json"
printf 'export type Order = { id: number }\n' > "$mini/$app/domain/order.ts"
printf "<script setup lang=\"ts\">\nimport type { Order } from '~/features/domain/order'\n</script>\n" > "$mini/$app/web/OrderView.vue"
extra() { # extra <architecture> [edges] [nodes] [routes]
  jq -n --argjson a "$1" --argjson e "${2:-[]}" --argjson n "${3:-[]}" --argjson r "${4:-[]}" '{nodes: $n, events: {}, environments: {}, variables: {}, apps: {}, summaries: {}, routes: $r, architecture: $a, edges: $e}' > "$mini/docs/map/extra.json"
}
build() { (cd "$mini" && git add -A && bash "$scripts/build-map.sh" "$work/$1" > "$work/out" 2>&1); }
git -C "$mini" init -q
git -C "$mini" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
undecided='{"style":"","pattern":"","doc":"","layers":[]}'
order="$app/domain/order.ts" view="$app/web/OrderView.vue"

extra "$undecided"
build undecided
check "アーキテクチャが空なら、未検討と出す" true "$(map "$work/undecided" '.nodes[] | select(.id == "architecture").summary | startswith("未検討")')"
check "import を矢印にする" "使う" "$(edge "$work/undecided" "$view" "$order")"
check "説明の中の </script> で、HTML が途中で終わらない" "</script> を含む説明。" "$(map "$work/undecided" '.nodes[] | select(.id | endswith("one.yml")).summary')"

extra '{"style":"ヘキサゴナル","pattern":"DDD","doc":"","layers":[{"name":"ドメイン","packages":["domain"],"summary":"業務の決まり"},{"name":"入口","packages":["web"],"summary":"HTTP"}]}'
build decided
check "決めたスタイルとパターンを出す" "ヘキサゴナル × DDD" "$(map "$work/decided" '.nodes[] | select(.id == "architecture").summary')"
check "ファイルを、フォルダの名前で層に分ける" "ドメイン,入口" "$(map "$work/decided" "[.nodes[] | select(.id == \"$order\" or .id == \"$view\") | .group] | join(\",\")")"

extra "$undecided" '[{"from":"なくなったファイル","to":"package.json","label":""}]'
if build stale; then status=0; else status=1; fi
check "手書きの部分がないものを指していれば、失敗する" 1 "$status"
check "失敗したとき、指している名前と直すファイルを出す" 1 "$(grep -c 'なくなったファイル.*docs/map/extra.json' "$work/out")"

extra "$undecided" '[{"from":"slack","to":"package.json","label":""}]' '[{"id":"slack","region":"github","group":"外のサービス","label":"Slack","summary":"知らせる"}]'
build newgroup
check "新しいグループの点を足せる" "外のサービス" "$(map "$work/newgroup" '.nodes[] | select(.id == "slack").group')"

extra "$undecided" '[]' '[{"id":"slack","region":"other","label":"Slack","summary":"知らせる"}]'
if build region; then status=0; else status=1; fi
check "画面にない区画の点があれば、失敗して名前を出す" "1 1" "$status $(grep -c '区画.*slack' "$work/out")"

extra "$undecided" '[]' '[{"id":"slack","region":"github","label":"Slack","summary":"知らせる","doc":"docs/notes/none.md"}]'
if build doc; then status=0; else status=1; fi
check "説明の文書（doc）がなければ、失敗して名前を出す" "1 1" "$status $(grep -c 'docs/notes/none.md.*docs/map/extra.json' "$work/out")"

mkdir -p "$mini/.github/docs"
printf '# 一の説明\n\n流れ。\n' > "$mini/.github/docs/one.md"
extra "$undecided"
for name in one.yml none.yml; do
  printf '| ファイル | ワークフロー | 読むとき |\n| --- | --- | --- |\n| [one.md](one.md) | `one.yml`、`%s` | 調べるとき |\n' "$name" > "$mini/.github/docs/README.md"
  if build guide; then status=0; else status=1; fi
  case "$name" in one.yml) expected="0 0" ;; *) expected="1 1" ;; esac
  check "文書の表に、ないワークフローの名前があるときだけ、失敗して名前と直すファイルを出す: $name" "$expected" "$status $(grep -c 'none.yml.*\.github/docs/README.md' "$work/out")"
done
rm -r "$mini/.github/docs"

route() { # route <手順に足す項目>
  jq -nc --argjson add "$1" '[{title: "流れ", steps: [{at: "package.json", text: "組み立てる"} + $add]}]'
}
extra "$undecided" '[]' '[]' "$(route '{"lane":"cluade"}')"
if build lane; then status=0; else status=1; fi
check "道順の担当（lane）の書き間違いがあれば、失敗して値と直すファイルを出す" "1 1" "$status $(grep -c 'cluade.*docs/map/extra.json' "$work/out")"

for add in '{}' '{"lane":"human"}' '{"lane":"auto"}' '{"lane":"claude"}'; do
  extra "$undecided" '[]' '[]' "$(route "$add")"
  if build lane; then status=0; else status=1; fi
  check "担当（lane）が正しいか、なければ、地図を作る: $add" 0 "$status"
done

extra "$undecided" '[]' '[]' "$(route '{"labels":["違うラベル"]}')"
if build label; then status=0; else status=1; fi
check "流れに書いたラベルが一覧になければ、失敗して名前と直すファイルを出す" "1 1" "$status $(grep -c '違うラベル.*docs/map/extra.json' "$work/out")"

extra "$undecided" '[]' '[]' "$(route '{}')"
jq '.overview = {main: [{who: "auto", name: "組み立てる", text: "", route: "違う流れ"}], loops: []}' "$mini/docs/map/extra.json" > "$work/extra.json" && cp "$work/extra.json" "$mini/docs/map/extra.json"
if build overview; then status=0; else status=1; fi
check "全体の図が、ない流れを指していれば、失敗して題名と直すファイルを出す" "1 1" "$status $(grep -c '違う流れ.*docs/map/extra.json' "$work/out")"

for add in '{"parallel":true}' '{"branch":true}'; do
  extra "$undecided" '[]' '[]' "$(route "$add")"
  if build first; then status=0; else status=1; fi
  check "前の手順と同じ段に置く手順が、流れの最初にあれば、失敗して題名と直すファイルを出す: $add" "1 1" "$status $(grep -c '「流れ」.*docs/map/extra.json' "$work/out")"
done

if [ "$failures" -gt 0 ]; then
  echo "${failures} 件が期待と違います"
  exit 1
fi
echo "すべて期待どおりです"
