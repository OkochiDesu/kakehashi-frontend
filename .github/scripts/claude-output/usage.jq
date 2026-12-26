# Claude の実行の記録から、数字と決まった語だけを取り出し、使用量の JSON にする。write-usage.sh が使う。
# 実行の記録には Claude が読んだ内容も入っているので、そのままでは残さない。$workflow は、ワークフローの名前
# 一覧にない名前は other にする。Claude が決められる文字を、そのまま残さないため
def known($names): . as $name | if any($names[]; . == $name) then $name else "other" end;
def time: if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$") then . else null end;
(map(select(.type == "result")) | last) as $result
| ([$result.permission_denials[]?.tool_use_id | strings | {key: ., value: true}] | from_entries) as $denied
| ([.[] | select(.type == "user") | (.timestamp | time) as $at | .message.content[]? | objects
    | select(.type == "tool_result" and (.tool_use_id | type) == "string")
    | {key: .tool_use_id, value: {at: $at, error: (.is_error == true)}}] | from_entries) as $results
| [.[] | select(.type == "assistant") | (.timestamp | time) as $at | .parent_tool_use_id as $caller
    | .message.content[]? | objects | select(.type == "tool_use" and (.id | type) == "string")
    | {
        id, caller: $caller,
        name: (.name | known(["Agent", "Bash", "Edit", "Glob", "Grep", "NotebookEdit", "Read", "Skill", "StructuredOutput", "Task", "TodoWrite", "WebFetch", "WebSearch", "Write"])),
        command: (if .name == "Bash" then (.input.command? // "" | tostring | [scan("[^\\s]+")][0] // "" | split("/") | last // ""
          | known(["actionlint", "awk", "bash", "cat", "cd", "cp", "curl", "diff", "echo", "find", "gh", "git", "grep", "head", "jq", "ls", "mise", "mkdir", "mv", "node", "perl", "pnpm", "python3", "rm", "sed", "shellcheck", "sort", "tail", "wc"])) else null end),
        # 呼び出した別の Claude の種類
        agent: (if .name == "Agent" or .name == "Task" then .input.subagent_type? // "general-purpose" | known(["Explore", "Plan", "general-purpose", "goldfish-review"]) else null end),
        subagent: ($caller != null),
        status: (if $denied[.id] then "denied" elif $results[.id] == null then "unknown" elif $results[.id].error then "error" else "ok" end),
        started_at: $at,
        ended_at: $results[.id].at
      }][:300]
# 別の Claude が使った道具には、その Claude を呼び出した道具の番号（この一覧の何番目か。0 から）を付ける
| map(.id) as $ids
| map(.caller as $caller | del(.id, .caller) + {parent: ($ids | index($caller))}) as $tools
| {
    $workflow,
    finished_at: (now | todate),
    run_id: (env.GITHUB_RUN_ID | tonumber),
    version: env.GITHUB_SHA,
    turns: ($result.num_turns | tonumber),
    cost_usd: ($result.total_cost_usd | tonumber),
    duration_ms: ($result.duration_ms | tonumber),
    models: [$result.modelUsage // {} | keys[] | select(test("^claude-[a-z]+-[0-9]{1,2}(-[0-9]{1,8}){0,2}$"))],
    tools: $tools
  }
