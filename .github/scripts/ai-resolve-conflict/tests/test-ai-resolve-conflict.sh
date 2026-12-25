#!/usr/bin/env bash
# ai-resolve-conflict/ のスクリプトと、ai-resolve-conflict.yml の中の検査を試す。PR の選び方の試験は pr-conflict-scan/tests/ にある。
#
# 目的
#   実際の PR で試すと、Claude の利用枠を使い、push やコメントが残る。
#   何も書き込まずに、push の前の検査と、PR への知らせ方が壊れていないかを数秒で確かめる。
#
# 全体の流れ
#
#   きっかけ: ci.yml の check ジョブ、または手元での実行
#     1. gh を偽のコマンドに置き換え、一時フォルダに、main と競合するブランチを持つリポジトリを作る
#     2. 場面ごとにスクリプトを動かし、期待する結果と比べる
#     3. ワークフローとスクリプトの間で、同じでなければならない部分を比べる
#   結果: 1つでも期待と違えば、すべて試した後で終了コード 1 にする
#
# 使い方: bash .github/scripts/ai-resolve-conflict/tests/test-ai-resolve-conflict.sh
#
# 前提
#   - 一時フォルダの中だけで動き、GitHub には何も書き込まない
set -u

scripts=$(cd "$(dirname "$0")/.." && pwd)
workflows="$scripts/../../workflows"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GH_REPO=owner/r GITHUB_REPOSITORY_OWNER=owner LABEL=PR_競合あり WORK="$work" RUNNER_TEMP="$work/tmp" GITHUB_OUTPUT="$work/output"
export GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=1
mkdir -p "$work/bin" "$work/tmp"
failures=0
# このファイル自体が検査に掛からないように、分けて書く
fake_token="ghp""_aaaaaaaaaaaaaaaaaaaaaaaa"

check() { # check <説明> <期待> <実際>
  if [ "$2" = "$3" ]; then echo "OK  $1"; else echo "NG  $1（期待: $2、実際: $3）"; failures=$((failures + 1)); fi
}

# 偽の gh。$WORK のファイルを応答として返し、書き込みの内容は $WORK/log に残す。
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "pr view"*headRefOid*) cat "$WORK/head" ;;
  "pr view"*labels*) cat "$WORK/labels" ;;
  "pr comment"*) { echo ">>> pr comment $2"; cat "${@: -1}"; } >> "$WORK/log" ;;
  "pr edit"*) echo ">>> $*" >> "$WORK/log" ;;
  *) echo "想定していない gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"
has() { if grep -qF -- "$1" "$work/log"; then echo あり; else echo なし; fi; }

echo "--- push と知らせ"
git init -q --bare "$work/origin.git"; git init -q -b main "$work/repo"; cd "$work/repo" || exit 1
git remote add origin "$work/origin.git"; git -C "$work/origin.git" config uploadpack.allowAnySHA1InWant true
mkdir -p .github/workflows; printf '1\n2\n3\n' > a.txt; echo x > .github/x; echo x > .github/workflows/x.yml; git add -A; git commit -qm init
git switch -qc ai/b7; printf '1\nPR\n3\n' > a.txt; git commit -qam pr; HEAD_SHA=$(git rev-parse HEAD)
git switch -q main; printf '1\nmain\n3\n' > a.txt; echo y > .github/x; echo y > .github/workflows/x.yml; git commit -qam main; MAIN_SHA=$(git rev-parse HEAD)
git push -q origin main
export HEAD_SHA MAIN_SHA PR_NUMBER=7 HEAD_BRANCH=ai/b7
handoff="$work/tmp/handoff"
# make_patch <名前> <a.txt の中身> [変えるファイル]: PR の版に main を取り込み、競合をその中身で解消した結果を作る
make_patch() {
  git switch -q --detach "$HEAD_SHA"
  git merge -q --no-commit "$MAIN_SHA" > /dev/null 2>&1
  printf '%b' "$2" > a.txt
  [ -z "${3:-}" ] || echo z > "$3"
  git add -A; git diff --cached --binary "$HEAD_SHA" > "$work/$1.patch"
  git merge --abort; git switch -q main
}
make_patch good '1\nPR\nmain\n3\n'
make_patch markers '1\n<<<<<<< HEAD\nPR\n=======\nmain\n>>>>>>> main\n3\n'
make_patch config '1\nPR\nmain\n3\n' .github/x
make_patch workflow '1\nPR\nmain\n3\n' .github/workflows/x.yml
result() { # result [変える項目（jq の式）]
  mkdir -p "$handoff"; echo a.txt > "$handoff/conflicts.txt"
  jq -n '{resolved: true, summary: "@someone 両方の行を残した"}' | jq "${1:-.}" > "$handoff/result.json"
}
apply() { # apply <説明> <期待する終了コード> <patch>
  : > "$work/log"; git push -qf origin "$HEAD_SHA:refs/heads/ai/b7"
  [ ! -d "$handoff" ] || cp "$work/$3.patch" "$handoff/changes.patch"
  bash "$scripts/apply-merge.sh" > "$work/out" 2>&1
  check "$1" "$2" "$?"
}
pushed() { git -C "$work/origin.git" "$@"; }
echo "$HEAD_SHA" > "$work/head"; echo PR_競合あり > "$work/labels"

result; apply "解消した結果を push する" 0 good
check "PR の版と main の版を親にする" "$HEAD_SHA $MAIN_SHA" "$(pushed log -1 --format=%P ai/b7)"
check "git の merge と同じ形のメッセージにする" "Merge branch 'main' into ai/b7" "$(pushed log -1 --format=%s ai/b7)"
check "解消した中身と、main のワークフローの変更を含める" "1 PR main 3/y" "$(pushed show ai/b7:a.txt | paste -sd' ')/$(pushed show ai/b7:.github/workflows/x.yml)"
check "main の作業フォルダは変えない" "main/" "$(sed -n 2p a.txt)/$(git status --porcelain)"
check "前に付けたラベルを外す" あり "$(has ">>> pr edit 7 --remove-label PR_競合あり")"
check "競合したファイルと、Claude の説明を書く" "あり/あり" "$(has '- `a.txt`')/$(has "両方の行を残した")"
check "人への通知を止める" なし "$(has @someone)"
: > "$work/labels"; apply "ラベルがなければ、外さずに push する" 0 good
check "ラベルがないときは外さない" なし "$(has "remove-label")"

result '.resolved = false | .summary = "目的が反する"'; apply "Claude が解消できなかったときは、知らせて終わる" 0 good
check "解消できなかったときは、push しない" "$HEAD_SHA" "$(pushed rev-parse ai/b7)"
check "ラベルを付け、Claude の説明とやり直し方を書く" "あり/あり/あり" "$(has ">>> pr edit 7 --add-label PR_競合あり")/$(has "目的が反する")/$(has "Run workflow")"
result; apply "競合の印が残っていれば、知らせて終わる" 0 markers
check "印が残っているときは、push せずにラベルを付ける" "$HEAD_SHA/あり" "$(pushed rev-parse ai/b7)/$(has "--add-label")"
apply "Claude に変えさせないファイルを main と違う中身にしていれば、知らせて終わる" 0 workflow
check "変えていたときは、push せずにラベルを付ける" "$HEAD_SHA/あり" "$(pushed rev-parse ai/b7)/$(has 'AI に変更させないファイル（`.github/workflows/x.yml`）')"
apply "ほかの設定は、main と違う中身でも push する（競合していない設定かは、まとめるときに調べる）" 0 config
check "解消した設定を push している" z "$(pushed show ai/b7:.github/x)"
result ".summary = \"$fake_token\""; apply "トークンの形があれば、失敗にする" 1 good
check "トークンがあるときは、push せずにラベルを付ける" "$HEAD_SHA/あり" "$(pushed rev-parse ai/b7)/$(has "--add-label")"
rm -rf "$handoff"; apply "成果物がなければ、知らせて終わる" 0 good
check "成果物がないときは、途中で止まったと書く" "$HEAD_SHA/あり" "$(pushed rev-parse ai/b7)/$(has "解消の途中で止まりました")"
result; echo other > "$work/head"; apply "解消している間に新しい push があれば、何もせずに終わる" 0 good
check "新しい push があるときは、何も書き込まない" "$HEAD_SHA/" "$(pushed rev-parse ai/b7)/$(cat "$work/log")"
echo "$HEAD_SHA" > "$work/head"

# GitHub は、workflows の権限がない App が .github/workflows/ を変える push を、このような文で拒否する
hook="$work/origin.git/hooks/pre-receive"
printf '#!/bin/sh\necho "refusing to allow a GitHub App to create or update workflow .github/workflows/ci.yml without workflows permission" >&2\nexit 1\n' > "$hook"
chmod +x "$hook"
apply "workflows の権限がなくて拒否されたら、知らせて終わる" 0 good
check "権限がないときは、理由を書いてラベルを付ける" "あり/あり" "$(has "kakehashi-ai[bot] には push が許されませんでした")/$(has "--add-label")"
printf '#!/bin/sh\necho "denied" >&2\nexit 1\n' > "$hook"
apply "ほかの理由で拒否されたら、知らせてから失敗にする" 1 good
check "ほかの理由のときも、ラベルを付ける" あり "$(has "push が拒否されました")"
rm -f "$hook"

echo "--- 解消した結果をまとめる（ai-resolve-conflict.yml の中のスクリプト）"
awk '/- name: 解消した結果をファイルにまとめる/ { step=1 } step && /run: \|/ { run=1; next } run && NF && !/^          / { exit } run { sub(/^          /, ""); print }' \
  "$workflows/ai-resolve-conflict.yml" > "$work/collect.sh"
git init -q -b main "$work/collect"; cd "$work/collect" || exit 1
mkdir -p .github/scripts/config-files; cp "$scripts/../config-files/filter-config-files.sh" .github/scripts/config-files/
printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n' | tee a.txt CLAUDE.md mise.toml > .github/x; git add -A; git commit -qm init
# CLAUDE.md は競合し、mise.toml は別の行なので Git が自動で合わせる。.github/x は変わらない
git switch -qc pr; sed -i 's/^1$/PR/' a.txt CLAUDE.md mise.toml; git commit -qam pr
git switch -q main; sed -i 's/^1$/main/' a.txt CLAUDE.md; sed -i 's/^9$/main/' mise.toml; git commit -qam main
collect() { # collect <解消の後に行う変更（シェルの命令）> [Claude の答え] : 競合を解消し、まとめた結果の resolved と summary を出す
  git switch -qf --detach pr; git clean -qfd
  git merge -q --no-commit main > /dev/null 2>&1
  rm -rf "$work/collected"; mkdir -p "$work/collected"
  git diff --name-only --diff-filter=U > "$work/collected/conflicts.txt"
  echo 解消 > a.txt; echo 解消 > CLAUDE.md; eval "$1"
  local answer='{"resolved": true, "summary": "合わせた"}'
  RESULT="${2:-$answer}" NONE="" HEAD_SHA=$(git rev-parse pr) MAIN_SHA=$(git rev-parse main) RUNNER_TEMP="$work/collected" \
    bash -eo pipefail "$work/collect.sh" > "$work/out" 2>&1
  local status=$?
  git merge --abort 2> /dev/null
  [ "$status" = 0 ] || { echo "終了コード $status"; return; }
  jq -r '"\(.resolved) \(.summary)"' "$work/collected/handoff/result.json"
}
check "競合した設定を解消し、Git が自動で合わせた設定があっても、解消できたことにする" "true 合わせた" "$(collect true)"
check "競合していない、設定ではないファイルの変更は止めない" "true 合わせた" "$(collect 'echo x > src.txt')"
check "競合していない設定を書き換えていれば、名前を書いて、解消できなかったことにする" \
  "false 競合していない設定のファイル（\`.github/x\`）も書き換えたため、push しませんでした。" "$(collect 'echo x > .github/x')"
check "Claude が解消できないと答えていれば、その理由を残して、書き換えたことを後ろに足す" \
  "false 目的が反する 競合していない設定のファイル（\`.github/x\`）も書き換えたため、push しませんでした。" \
  "$(collect 'echo x > .github/x' '{"resolved": false, "summary": "目的が反する"}' | tr -s '\n' ' ' | sed 's/ $//')"
check "設定のファイルを足したときも、消したときも同じ" "false/false" "$(collect 'echo x > .github/new' | cut -d' ' -f1)/$(collect 'rm .github/x' | cut -d' ' -f1)"
check "Git が自動で合わせた設定を、後から書き換えたときも同じ" false "$(collect 'echo x > mise.toml' | cut -d' ' -f1)"
check "一覧のスクリプトを空にされても、main の版で調べる" false "$(collect ': > .github/scripts/config-files/filter-config-files.sh' | cut -d' ' -f1)"

echo "--- ワークフローとスクリプトの食い違い"
step() { awk '/- name: 成果物にトークンが含まれていないか/ { p=1 } /- name: publish ジョブに渡す/ { p=0 } p' "$workflows/$1"; }
check "成果物の検査は、ai-implement.yml と同じ" "$(step ai-implement.yml | cksum)" "$(step ai-resolve-conflict.yml | cksum)"
# allowed_bots を指定すると auto mode にならず、ファイルの書き換えが拒否される（infra-0016）
check "Claude に auto mode を指定する" 1 "$(grep -cE '^ +--permission-mode auto$' "$workflows/ai-resolve-conflict.yml")"
[ -n "$(step ai-resolve-conflict.yml)" ]; check "比べる部分を取り出せている" 0 "$?"

echo
if [ "$failures" -eq 0 ]; then echo "すべて期待どおり"; else echo "${failures}件が期待と違う"; exit 1; fi
