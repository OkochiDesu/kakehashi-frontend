# リポジトリのファイルの一覧から、地図の点（nodes）と矢印（edges）を作る。build-map.sh が呼び出す。
# 入力: [{path, text, yaml?}]。引数: $extra（docs/map/extra.json）、$ruleset（main の保護。読めなければ null）、$repo、$commit、$date

def lines: split("\n");
def base: split("/") | last;
# 先頭のコメントを、最初の文（summary）と、見出しごとの本文（sections）に分ける。書き方は docs/rules/ の2つのひな形
def header:
  [lines[] | rtrimstr("\r")] | (if (.[0] // "") | startswith("#!") then .[1:] else . end)
  | . as $all | ([range(0; length) | select($all[.] | startswith("#") | not)] | first // ($all | length)) as $end
  | [$all[:$end][] | sub("^# ?"; "")]
  | reduce .[] as $line ({summary: [], sections: []};
      if $line | test("^(目的|全体の流れ|前提)") then .sections += [{title: ($line | capture("^(?<t>目的|全体の流れ|前提)").t), lines: []}] | .in = true
      elif $line | test("^(使い方|使う環境変数)") then .in = false | .skip = true
      elif .in then .sections[-1].lines += [$line | sub("^  "; "")]
      elif .skip or ($line == "" and (.summary | length) > 0) then .skip = true
      elif $line != "" then .summary += [$line] else . end)
  | {summary: (.summary | join("")),
     sections: [.sections[] | .lines |= (map(select(test("^\\s*│?\\s*$") | not)))]};
# Markdown の最初の見出しと、最初の段落。先頭の設定（---）があれば、その name と description を使う
def markdown:
  . as $md
  | if startswith("---\n") then
    (split("\n---\n")[0] | lines) as $front
    | {label: ([$front[] | select(startswith("name: ")) | ltrimstr("name: ")] | first),
       summary: ([$front[] | select(startswith("description: ")) | ltrimstr("description: ")] | first
         // ($md | split("\n---\n")[1:] | join("\n") | gsub("\\[(?<t>[^\\]]*)\\]\\([^)]*\\)"; .t) | gsub("^\\s+|\\s+$"; "")))}
  else
    {label: ([lines[] | select(startswith("# ")) | ltrimstr("# ")] | first),
     summary: (gsub("(?s)```.*?```"; "") | [lines[] | select(startswith("最後に確認した日") | not) | select(test("^[^#\\s<|`>-]"))] | first // "" | gsub("\\[(?<t>[^\\]]*)\\]\\([^)]*\\)"; .t) | gsub("[`*]"; ""))}
  end;
# on: は、文字列、配列、オブジェクトのどれでも書けるので、オブジェクトにそろえる
def triggers: .on | if type == "string" then {(.): null} elif type == "array" then map({(.): null}) | add else . end;
def aslist: if . == null then [] elif type == "array" then . else [.] end;
def environment_name: .environment | if type == "object" then .name else . end;
def found($re): [scan($re)] | map(if type == "array" then .[0] else . end) | unique;
# 部品の名前として探す文字列。同じ名前のファイルがあるものは、フォルダの名前も付ける。探せないものは null
def token:
  if endswith("/action.yml") then split("/") | .[-3:-1] | join("/")
  elif test("README\\.md$|\\.(vue|ts)$|^package\\.json$") then null
  # docs/rules/ に同じ名前の文書があるので、パス全体で探す
  elif startswith(".claude/rules/") then .
  elif test("^\\.github/(scripts|workflows)/|^\\.claude/(hooks|scripts)/") then base
  else split("/") | .[-2:] | join("/") end;
# ほかの名前の一部（gh-ai.sh と require-gh-ai.sh など）には当てはめない。docs/rules/ の文書（rules/ で始まる）を探すときは、.claude/rules/ の名前にも当てはめない
def mentions($token): contains($token) and test("(^|[^A-Za-z0-9_-])" + (if $token | startswith("rules/") then "(?<!\\.claude/)" else "" end) + ($token | gsub("\\."; "\\.")) + "($|[^A-Za-z0-9_-])");
# Markdown のリンクと、強調、コードの印を外す
def plain: gsub("\\[(?<t>[^\\]]*)\\]\\([^)]*\\)"; .t) | gsub("[`*]"; "");
# .github/status.md から、ラベルの意味と次に行うこと（3列の表）、移り変わり（図）を読む
def states:
  {meanings: ([lines[] | capture("^\\| `(?<name>[^`]+)` \\| (?<meaning>[^|]+) \\| (?<next>[^|]+) \\|$") | {key: .name, value: {meaning: (.meaning | plain), next: (.next | plain)}}] | from_entries),
   moves: (([lines[] | capture("^ +(?<id>\\w+): (?<label>.+)$") | {key: .id, value: .label}] | from_entries) as $alias
     | [lines[] | capture("^ +(?<from>\\S+) --> (?<to>\\S+): (?<why>.+)$") | {from: ($alias[.from] // null), to: ($alias[.to] // null), why}])};
def comment_line: test("^\\s*(#|//|/?\\*|<!--)");

. as $files
| $extra_file[0] as $extra | $ruleset_file[0] as $ruleset
| ($files | map({key: .path, value: .text}) | from_entries) as $text
| [$files[] | select(.yaml)] as $workflows
| ($workflows | map({key: .yaml.name, value: .path}) | from_entries) as $by_name

# ADR と、試験の一覧。点にはせず、関係する点の説明に出す
| [$files[] | select(.path | test("^docs/adr/(infra|impl)-")) | {path, title: (.text | lines[0] | ltrimstr("# ")), id: (.path | base | capture("^(?<i>[a-z]+-[0-9]+)").i), text}] as $adrs
| [$files[] | select(.path | test("/tests/test-[^/]+\\.sh$")) | .path] as $tests
| ([$files[] | .labels // empty] | add // []) as $label_list
| [$label_list[].name] as $labels
| (($text[".github/status.md"] // "") | states) as $states
| [($text[".github/docs/README.md"] // "") | lines[] | capture("^\\| \\[(?<file>[^\\]]+)\\]\\([^)]*\\) \\| (?<flows>[^|]+) \\|")
    | {path: ".github/docs/\(.file)", flows: [.flows | scan("`([^`]+\\.yml)`")[0] | ".github/workflows/\(.)"]}] as $guides

# 1. ファイルから作る点
| [$files[] | . as $f | .path as $p | ($p | base) as $b
  | (if .yaml then
       (.yaml | tostring) as $s
       | {region: (if $s | contains("anthropics/claude-code-action") then "wf-ai"
                   elif (.yaml | triggers | has("pull_request") and (has("push") | not)) then "wf-check" else "wf-state" end),
          label: ($b | rtrimstr(".yml")), name: .yaml.name}
     elif $p | test("^\\.github/scripts/[^/]+/[^/]+\\.(sh|jq)$") then {region: "scripts", label: ($b | rtrimstr(".sh")), folder: ($p | split("/")[2])}
     elif $p | test("^\\.github/actions/.+/action\\.yml$") then {region: "scripts", label: ($p | split("/")[-2]), folder: "actions"}
     elif $p | test("^\\.github/(labels\\.yml|actionlint\\.yaml|dependabot\\.yml|followup-issue\\.md|pull_request_template\\.md|ISSUE_TEMPLATE/.+\\.yml)$") then {region: "github", group: "テンプレートと定義", label: $b}
     elif $p == "CLAUDE.md" or $p == ".claude/settings.json" then {region: "claude", group: "ルールと設定", label: $b}
     elif $p | test("^\\.claude/rules/") then {region: "claude", group: "ルールと設定", label: "rules/\($b | rtrimstr(".md"))"}
     elif $p | test("^\\.claude/(hooks|scripts)/[^/]+\\.(sh|awk)$") then {region: "claude", group: "スキル・hook など", label: ($b | rtrimstr(".sh"))}
     elif $p | test("^\\.claude/(agents/.+\\.md|skills/.+/SKILL\\.md)$") then {region: "claude", group: "スキル・hook など", label: ($f.text | markdown.label)}
     elif $p | test("^(\\.devcontainer/(Dockerfile|devcontainer\\.json|.+\\.sh)|\\.githooks/.+|mise\\.toml)$") then {region: "env", label: $b}
     elif $p | test("^(package\\.json|tsconfig\\.json|pnpm-workspace\\.yaml|\\.nuxtrc|[a-z]+\\.config\\.(ts|mjs))$") then {region: "app", group: "ビルド", label: $b}
     elif $p | test("^app/.+\\.(vue|ts)$") then
       # 層を決めたら、フォルダの名前で層に分ける
       {region: "app", label: ($p | ltrimstr("app/")),
        group: ([$extra.architecture.layers[] | select(.packages | any(. as $k | $p | contains("/" + $k + "/"))) | .name] | first // "アプリ本体")}
     elif $p | test("^test/.+\\.test\\.ts$") then {region: "app", group: "テスト", label: ($p | ltrimstr("test/"))}
     elif $p | test("^(docs/(rules|notes)|\\.github/docs)/") and $b != "README.md" then {region: "docs", label: ($f.text | markdown.label)}
     elif $p == "docs/TODO.md" or $p == "SECURITY.md" or $p == "README.md" or $p == ".github/status.md" then {region: "docs", label: (if $p == ".github/status.md" then ($f.text | markdown.label) else $b end)}
     else empty end)
  + {id: $p, path: $p}
  | . as $n
  | (if $p | test("\\.md$") then {summary: ($f.text | markdown.summary), sections: []}
     elif $p | endswith("/action.yml") then {summary: ([$f.text | lines[] | select(startswith("description: ")) | ltrimstr("description: ") | gsub("^\"|\"$"; "")] | first), sections: []}
     elif $p | test("\\.(vue|ts|mjs|json)$|Dockerfile$") then {summary: "", sections: []}
     else ($f.text | header) end) as $h
  | $n + $h + {summary: ($extra.summaries[$p] // $h.summary)}
  # そのファイルに触れている ADR と、そのファイルが触れている ADR
  | . + {adrs: [$adrs[] | . as $a | select(($f.text | contains($a.id)) or ($b != "README.md" and ($a.text | contains($b)))) | {path, title}]}
  | . + {tests: (if .folder then [$tests[] | select(startswith(".github/scripts/\($n.folder)/"))] else [] end)}
  # 説明の文書。.github/docs/README.md の表で、ワークフローと結び付ける
  | . + {guides: [$guides[] | select(.flows | index($p)) | .path], explains: ([$guides[] | select(.path == $p) | .flows[]])}
  # 名前が書かれているラベル。Dependabot が付ける dependencies などは、別の意味でも使う言葉なので探さない
  | . + {labels: (if $f.yaml or .region == "scripts" then ([$f.text | lines[] | select(comment_line | not)] | join("\n")) as $body | [$labels[] | select(test("^(Issue|PR)_")) | select(. as $l | $body | contains($l))] else [] end)}
  | . + {facts: []}
  | if $f.yaml then
      .facts = [
        ["ジョブ", ([$f.yaml.jobs | keys_unsorted[]] | join("、"))],
        ["使う Action", ([$f.yaml.jobs[].steps[]?.uses // empty | split("@")[0] | select(startswith("./") | not)] | unique | join("、"))],
        ["使う鍵", ([$f.yaml | tostring | found("secrets\\.([A-Z_]+)")[] | select(. != "GITHUB_TOKEN")] | join("、"))]
      ] | .facts |= map(select(.[1] != ""))
    elif $p == "package.json" then
      .facts = ($f.text | fromjson | [["Nuxt", .dependencies.nuxt], ["TypeScript", .devDependencies.typescript], ["ライブラリ", (.dependencies // {} | keys | join("、"))]] | map(select(.[1] // "" != "")))
    else . end
  ] as $file_nodes

# 部品の名前が書かれている行。直すときに見る場所として、呼び出し元の行（code）、試験（test）、コメント（comment）、文書（doc）に分ける。
# ADR は「関係する設計判断」に出すので除く。このファイルは、部品を分けるために名前を並べているだけなので除く
| ([$files[] | select(.path | test("^docs/adr/|/references/|/collect\\.jq$") | not) | . as $f
    | [$file_nodes[] | (.path | token) as $token | select($token and .path != $f.path and ($f.text | contains($token))) | {id, token: $token}] as $targets
    | select($targets != []) | (.text | lines) as $all | range(0; $all | length) as $i | $all[$i] | select(length < 2000) | . as $line
    | $targets[] | select(.token as $t | $line | mentions($t))
    | {id, path: $f.path, line: ($i + 1),
       kind: (if $f.path | test("/tests/|^test/") then "test" elif $f.path | endswith(".md") then "doc" elif $line | comment_line then "comment" else "code" end),
       text: ($line | sub("^[\\s#/*]+"; "") | .[:160])}
    # 先頭の「全体の流れ」で、呼び出すファイルを示すだけの行は、呼び出し元と同じ内容なので除く
    | select((.kind == "comment" and (.text | contains(" … "))) | not)]
   | group_by(.id) | map({key: .[0].id, value: map(del(.id))}) | from_entries) as $refs

# 2. ファイルではない点。イベント、鍵の置き場所、変数、App は、ワークフローで使われているものだけを出す
| ($workflows | map(.yaml | triggers | keys[]) | unique - ["workflow_run", "repository_dispatch"]) as $events
| ([$workflows[].yaml.jobs[] | {env: environment_name, secrets: (tostring | found("secrets\\.([A-Z_]+)"))} | select(.env)] | group_by(.env)
   | map({env: .[0].env, secrets: (map(.secrets) | add | unique)})) as $environments
| ($workflows | map(.yaml | tostring | found("vars\\.([A-Z_]+)")) | add // [] | unique) as $variables
| ($workflows | map(.yaml | tostring | found("secrets\\.([A-Z_]+)")) | add // [] | unique) as $secrets
| ([$extra.nodes[] | if .id == "main-rule" and $ruleset then
        ([$ruleset.rules[] | select(.type == "pull_request") | .parameters]
          | {required_approving_review_count: (map(.required_approving_review_count) | max), required_review_thread_resolution: any(.[]; .required_review_thread_resolution)}) as $pr
        | .facts = [["必須の検査", ([$ruleset.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context] | join("、"))],
                    ["必要な承認", "\($pr.required_approving_review_count // 0)人"],
                    ["指摘の解決", (if $pr.required_review_thread_resolution then "すべて解決するまでマージできない" else "求めない" end)]]
      else . end]
   + [$events[] | {id: "event:\(.)", region: "github", group: "イベント", label: ($extra.events[.] // .), summary: "GitHub のイベント \(.)。発生すると、つながっているワークフローが動く。"}]
   + [$environments[] | {id: "env:\(.env)", region: "github", group: "鍵・変数・bot", label: .env, summary: ($extra.environments[.env] // ""), doc: "docs/notes/github-actions.md",
        facts: [["種類", "Environment"], (if .secrets == [] then empty else ["入っている鍵", (.secrets | join("、"))] end)]}]
   + [$variables[] | {id: "var:\(.)", region: "github", group: "鍵・変数・bot", label: ., summary: ($extra.variables[.] // ""), facts: [["種類", "リポジトリの変数"]]}]
   + [$extra.apps | to_entries[] | select(.key as $k | $secrets | index($k)) | .value + {region: "github", group: "鍵・変数・bot", doc: "docs/notes/github-app.md", facts: [["種類", "GitHub App"]]}]
   + [{id: "architecture", region: "app", group: "設計", label: "アーキテクチャ", doc: $extra.architecture.doc,
        summary: (if $extra.architecture.style == "" and $extra.architecture.pattern == "" then "未検討。決めたら docs/map/extra.json の architecture に書くと、ファイルが層ごとに分かれて出る。"
                  else ([$extra.architecture.style, $extra.architecture.pattern] | map(select(. != "")) | join(" × ")) end),
        facts: [$extra.architecture.layers[] | [.name, .summary]]}]
   + [{id: "adr", region: "docs", label: "設計判断（ADR）", path: "docs/adr/README.md", summary: "何を、なぜ決めたかの記録。\($adrs | length)件。", adrs: [$adrs[] | {path, title}]}]
   + [{id: "script-tests", region: "scripts", label: "スクリプトのテスト", folder: "tests/", path: ".github/scripts/README.md", summary: "スクリプトごとのテスト。\($tests | length)本。CI がすべて動かす。", tests: $tests}]
  ) as $other_nodes

| ([$file_nodes[] | . + {refs: ($refs[.id] // [])}] + $other_nodes) as $nodes
| ($nodes | map(.id)) as $ids

# 3. 矢印
| ([$workflows[] | . as $w | .path as $p | (.yaml | triggers) as $on
    # きっかけ → ワークフロー
    | ($on | to_entries[] | select(.key != "workflow_run" and .key != "repository_dispatch")
        | {from: "event:\(.key)", to: $p, label: (.value.types? // [] | aslist | join("、"))}),
      # types が requested だけのときは、相手の終了を待たず、開始時に動く
      ($on.workflow_run?.workflows? // [] | aslist[]
        | {from: $by_name[.], to: $p, label: (if ($on.workflow_run.types? // [] | aslist) == ["requested"] then "開始時に起動" else "実行後に起動" end)}),
      # repository_dispatch は、同じ種類の名前を送っているワークフローからつなぐ
      ($on.repository_dispatch?.types? // [] | aslist[] | . as $type | $workflows[]
        | select(.path != $p and (.yaml | tostring | contains("/dispatches") and contains($type))) | {from: .path, to: $p, label: "依頼"}),
      # ワークフロー → 使うもの（ジョブごと）
      # $SCRIPTS は、Claude が動いた後に GitHub から取り直した claude-output/ のフォルダ
      ($w.yaml.jobs | to_entries[] | .key as $job | (.value | tostring | gsub("\\$SCRIPTS/"; ".github/scripts/claude-output/")) as $s | .value
        | ($file_nodes[] | select(.id != $p and .id != "README.md" and .id != "CLAUDE.md" and .id != "SECURITY.md" and .id != "mise.toml" and (.path as $q | $s | contains($q))) | {from: $p, to: .id, label: $job}),
          ($file_nodes[] | select(.path | startswith(".claude/agents/")) | select(.label as $l | $s | contains($l)) | {from: "claude-actions", to: .id, label: "レビューを依頼"}),
          (select($s | test("\\./\\.github/actions/[a-z-]+")) | $s | found("\\./(\\.github/actions/[a-z-]+)")[] | {from: $p, to: "\(.)/action.yml", label: $job}),
          (select($s | contains("anthropics/claude-code-action")) | {from: $p, to: "claude-actions", label: $job}),
          (select($s | contains("\"run\":\"mise run build")) | {from: $p, to: "package.json", label: $job}),
          (select($s | contains("tests/test-")) | {from: $p, to: "script-tests", label: $job}),
          (environment_name // empty | {from: $p, to: "env:\(.)", label: $job}),
          ($s | found("vars\\.([A-Z_]+)")[] | {from: $p, to: "var:\(.)", label: $job}),
          ($s | found("secrets\\.([A-Z_]+)")[] | $extra.apps[.] // empty | {from: $p, to: .id, label: $job}),
          (select($job as $j | $ruleset and ([$ruleset.rules[] | .parameters.required_status_checks? // [] | .[].context] | index($j))) | {from: "main-rule", to: $p, label: "成功が必須"}))]
  # スクリプトと Claude の設定が、コメント以外で触れているファイル
  + [$file_nodes[] | select(.region == "scripts" or .region == "claude" or .region == "env") | select(.id != "CLAUDE.md" and (.id | endswith("/collect.jq") | not)) | . as $n
      | ($text[$n.path] | if $n.path | endswith(".md") then . else [lines[] | select(test("^\\s*#") | not)] | join("\n") end
          # jq の include は、拡張子を付けずに書く
          | gsub("include \"(?<name>[a-z-]+)\""; "\(.name).jq")) as $body
      | $file_nodes[] | select(.id != $n.id and .region != "app" and .region != "docs" or (.path | startswith("docs/rules/")))
      | (.path | token) as $token
      | select(.id != $n.id and $token and ($token | contains("/") or test("\\.(sh|jq|awk)$")) and ($body | mentions($token))) | {from: $n.id, to: .id, label: "使う"}]
  # アプリの中
  + [$file_nodes[] | select(.region == "app" and .id != "package.json")
      | {from: "package.json", to: .id, label: (if .group == "テスト" then "テストを動かす" else "ビルドする" end)}]
  # 「~/」で始まる import。Nuxt が自動で読み込むコンポーネントなどは、import がないので出ない
  + [$file_nodes[] | select(.path | test("^(app|test)/.+\\.(vue|ts)$")) | . as $n | $file_nodes[] | select(.path | startswith("app/"))
      | select(.path | sub("^app/"; "~/") | rtrimstr(".ts") | . as $module | $text[$n.path] | contains("from \u0027\($module)\u0027"))
      | {from: $n.id, to: .id, label: "使う"}]
  + $extra.edges
  ) as $edges

# 4. 手書きの部分が、実際のファイルと食い違っていないかを確かめる
| ([$edges[] | .from, .to] + [$extra.routes[].steps[].at] | unique - $ids) as $unknown
| (($extra.summaries | keys) + [$nodes[].doc // empty | select(. != "")] | unique - ($files | map(.path))) as $stale
# 文書の表にないワークフローの名前があると、画面で文書の説明が途中で止まる
| ([$guides[] | .path, .flows[]] | unique - $ids) as $wrong_guides
| if $wrong_guides != [] then error("文書の表に、地図にない名前があります: \($wrong_guides | join("、"))。.github/docs/README.md を直してください") else . end
# 画面にない区画の点は、カードを置けない。区画を増やすときは、docs/map/index.html の regions も直す
| [$nodes[] | select(.region | IN("wf-ai", "wf-check", "wf-state", "github", "scripts", "claude", "env", "docs", "app") | not) | .id] as $homeless
| if $homeless != [] then error("区画（region）の名前が違います: \($homeless | join("、"))。docs/map/extra.json を直してください") else . end
# 図は3つの列しか持たない。列を増やすときは、docs/map/index.html の lanes も直す
| [$extra.routes[].steps[] | select(has("lane") and (.lane | IN("human", "auto", "claude") | not)) | .lane | tostring] as $wrong_lanes
| if $wrong_lanes != [] then error("担当（lane）に書けるのは human、auto、claude だけです: 「\($wrong_lanes | join("、"))」。docs/map/extra.json を直してください") else . end
| if ($unknown + $stale) != [] then
    error("地図にないものを指しています: \($unknown + $stale | join("、"))。名前を変えたか消したときは、docs/map/extra.json を直してください")
  else . end
# parallel と branch の手順は、前の手順と同じ段に置く。前の手順がなければ、置く段がない
| [$extra.routes[] | select(.steps[0] | .parallel or .branch) | .title] as $no_column
| if $no_column != [] then error("流れの最初の手順には、parallel と branch を書けません: 「\($no_column | join("、"))」。docs/map/extra.json を直してください") else . end
# 流れの手順に書いたラベルは、ラベルの一覧にあるものだけにする
| ([$extra.routes[].steps[].labels[]?] | unique - $labels) as $wrong_labels
| if $wrong_labels != [] then error("ラベルの一覧にない名前です: \($wrong_labels | join("、"))。docs/map/extra.json を直してください") else . end
| ([$extra.overview // {} | .main[]?, .loops[]? | .route] | unique - [$extra.routes[].title]) as $wrong_routes
| if $wrong_routes != [] then error("流れの題名にない名前です: 「\($wrong_routes | join("、"))」。docs/map/extra.json の overview を直してください") else . end

| {repo: $repo, commit: $commit, date: $date, nodes: $nodes,
   # 同じ2点の間の矢印は1本にまとめ、ラベルを並べる
   edges: ($edges | group_by([.from, .to]) | map({from: .[0].from, to: .[0].to, label: (map(.label) | map(select(. != "" and . != null)) | unique | join("、"))})),
   layers: [$extra.architecture.layers[].name], routes: $extra.routes, overview: ($extra.overview // {main: [], loops: []}),
   labels: [$label_list[] | . as $l | ($states.meanings[$l.name] // {}) as $m
     | {name, color, description, meaning: ($m.meaning // $l.description), next: ($m.next // ""),
        kind: ($l.name | if startswith("Issue_") then "Issue" elif startswith("PR_") then "PR" else "" end),
        # 誰の番か。「次に行うこと」と意味の書き出しから決める
        turn: (if $m.next == null then "" elif $m.meaning | endswith("マージした") then "done" elif $m.next | test("^(待つ|[^。]*、待つ。)") then "wait" else "human" end),
        before: [$states.moves[] | select(.to == $l.name) | {name: (.from // ""), why}],
        after: [$states.moves[] | select(.from == $l.name) | {name: (.to // ""), why}],
        parts: [$file_nodes[] | select(.labels | index($l.name)) | .id]}]}
