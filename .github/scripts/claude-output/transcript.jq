# Claude の実行の記録から、プロンプト、返答、コマンドの全文を取り出す。write-usage.sh が使う。
# ファイルを読んだ結果と、コマンドの出力は入れない。inputs と answers は、usage.jq の tools と同じ順に並べる。$prompt は、Claude に渡した指示
[.[] | select(.type == "assistant") | . as $message | .message.content[]? | objects
  | . + {at: $message.timestamp, subagent: ($message.parent_tool_use_id != null), caller: $message.parent_tool_use_id}] as $blocks
| [$blocks[] | select(.type == "tool_use" and (.id | type) == "string")][:300] as $calls
| ($calls | map(.id)) as $ids
# 別の Claude が、呼び出した Claude に返した文章。ほかの道具の結果は、ファイルの中身などが入るので残さない
| ([.[] | select(.type == "user") | .message.content[]? | objects | select(.type == "tool_result" and (.tool_use_id | type) == "string")
    | {key: .tool_use_id, value: (.content | if type == "array" then [.[] | objects | .text? | strings] | join("\n") elif type == "string" then . else "" end)}] | from_entries) as $answers
| (map(select(.type == "result")) | last) as $result
| {
    prompt: $prompt[:100000],
    output: (if $result.structured_output then ($result.structured_output | tojson) else ($result.result // "" | tostring) end)[:20000],
    inputs: [$calls[] | .input | if type == "object" then
        with_entries(select((.key | IN("command", "file_path", "path", "pattern", "prompt", "skill")) and (.value | type) == "string") | .value |= .[:5000])
      else {} end],
    answers: [$calls[] | if .name == "Agent" or .name == "Task" then $answers[.id] // "" | .[:20000] else null end],
    replies: [$blocks[] | select(.type == "text" and (.text | type) == "string") | .caller as $caller | {at, subagent, parent: ($ids | index($caller)), text: .text[:20000]}][:300]
  }
