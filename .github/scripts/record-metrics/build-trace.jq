# 1つの PR の数字を、OpenTelemetry の形（OTLP の JSON）のトレースにする。send-metrics.sh が呼び出す。
# 入力: summarize-pr.jq が書いた JSON。引数: $trace（トレースの番号）、$repo（リポジトリの名前）

# 1秒より細かい時刻も受け取る（道具の時刻はミリ秒まである）
def nano: capture("^(?<s>[^.Z]+)([.](?<ms>[0-9]+))?Z$") | "\(.s + "Z" | fromdate)\(.ms // "" | . + "000000000"[length:])";
def text($key; $value): {key: $key, value: {stringValue: ($value | tostring)}};
# 値がなければ、項目そのものを付けない
def optional($key; $value): if $value == null or $value == "" then [] else [text($key; $value)] end;
# 区間の番号は8バイト。トレースの番号の後ろに、並び順を付けて決める
def span_id($n): $trace[:12] + ($n + 1 | tostring | "0000"[length:] + .);
def reply_id($run; $n): $trace[22:31] + ($run | tostring | "000"[length:] + .) + ($n | tostring | "0000"[length:] + .);
def tool_id($run; $n): $trace[12:21] + ($run | tostring | "000"[length:] + .) + ($n | tostring | "0000"[length:] + .);

# 別の Claude の動きは、その Claude を呼び出した道具の下に置く。番号がない古い記録では、ワークフローの下に置く
def parent_id($run; $parent): if ($parent | type) == "number" then tool_id($run; $parent) else span_id($run + 1) end;

. as $pr
# Langfuse は、トレースの項目で絞り込めるように、すべての区間に同じ項目を付けることを求めている
| ([ text("langfuse.trace.name"; "PR #\(.pr)"),
    text("langfuse.environment"; "github"),
    {key: "langfuse.trace.tags", value: {arrayValue: {values: [{stringValue: .made_by}]}}},
    text("langfuse.trace.metadata.pr"; .pr),
    text("langfuse.trace.metadata.issue"; .issue // "なし"),
    text("langfuse.trace.metadata.made_by"; .made_by),
    text("langfuse.trace.metadata.pr_url"; "https://github.com/\($repo)/pull/\(.pr)")
  ]
  + (if .issue then [text("langfuse.trace.metadata.issue_url"; "https://github.com/\($repo)/issues/\(.issue)")] else [] end)) as $common
| {resourceSpans: [{
    resource: {attributes: [text("service.name"; "kakehashi-frontend")]},
    scopeSpans: [{
      scope: {name: "record-metrics"},
      spans: (
        # 依頼からマージまでの全体。Langfuse の一覧にはこの名前が並ぶので、どの PR か分かるようにする
        [{traceId: $trace, spanId: span_id(0), name: "PR #\(.pr)", kind: 1,
          startTimeUnixNano: (.started_at | nano), endTimeUnixNano: (.merged_at | nano),
          attributes: ($common + [
            text("langfuse.observation.type"; "span"),
            text("langfuse.observation.input"; {pr: "https://github.com/\($repo)/pull/\(.pr)", issue: (if .issue then "https://github.com/\($repo)/issues/\(.issue)" else null end), made_by} | tojson),
            text("langfuse.observation.output"; {human_findings, human_questions, ai_findings, first_ci_passed, judged_human_review_needed, fix_pushes, ai_questions, manual_commits, hours, cost_usd} | tojson)])}]
        + [.usage | to_entries[] | .key as $i | .value | (.finished_at | fromdate) as $end | (.tools // []) as $tools | (.transcript // {}) as $transcript
          | "\($end - (.duration_ms / 1000 | floor))000000000" as $start
          | {traceId: $trace, spanId: span_id($i + 1), parentSpanId: span_id(0), name: .workflow, kind: 1,
             startTimeUnixNano: $start, endTimeUnixNano: "\($end)000000000",
             attributes: ($common + [
               text("langfuse.observation.type"; "generation"),
               text("langfuse.observation.model.name"; .models[0] // "不明"),
               text("langfuse.observation.cost_details"; {total: .cost_usd} | tojson),
               text("langfuse.observation.metadata.turns"; .turns)]
               # 使った指示の版と、実行ログへのリンク
               + optional("langfuse.version"; .version)
               + (if .run_id then [text("langfuse.observation.metadata.run_url"; "https://github.com/\($repo)/actions/runs/\(.run_id)")] else [] end)
               + optional("langfuse.observation.input"; $transcript.prompt)
               + optional("langfuse.observation.output"; $transcript.output)
               # 道具の記録がない古い使用量では、0回と区別するため、回数を送らない
               + (if .tools == null then [] else [
                 text("langfuse.observation.metadata.tools"; $tools | length),
                 text("langfuse.observation.metadata.tool_errors"; [$tools[] | select(.status == "error")] | length),
                 text("langfuse.observation.metadata.tool_denials"; [$tools[] | select(.status == "denied")] | length)] end))},
            # 道具を1回使うごとに、1つの区間にする
            ($tools | to_entries[] | .key as $n | .value
              | (if .started_at then .started_at | nano else $start end) as $from
              | {traceId: $trace, spanId: tool_id($i; $n), parentSpanId: parent_id($i; .parent), kind: 1,
                 name: (.name + (if .command // .agent then ": \(.command // .agent)" else "" end)),
                 startTimeUnixNano: $from, endTimeUnixNano: (if .ended_at then .ended_at | nano else $from end),
                 attributes: ($common + [
                   text("langfuse.observation.type"; if .name == "Agent" or .name == "Task" then "agent" else "tool" end),
                   text("langfuse.observation.level"; {error: "ERROR", denied: "WARNING"}[.status] // "DEFAULT"),
                   text("langfuse.observation.metadata.status"; .status),
                   text("langfuse.observation.metadata.subagent"; .subagent)]
                   + ($transcript.inputs[$n] // {} | if . == {} then [] else [text("langfuse.observation.input"; tojson)] end)
                   + optional("langfuse.observation.output"; $transcript.answers[$n]?))}),
            # Claude が途中で書いた文章も、1つずつ区間にする
            ($transcript.replies // [] | to_entries[] | .key as $n | .value
              | ([.at | strings | try nano catch empty][0] // $start) as $from
              | {traceId: $trace, spanId: reply_id($i; $n), parentSpanId: parent_id($i; .parent), kind: 1, name: "返答",
                 startTimeUnixNano: $from, endTimeUnixNano: $from,
                 attributes: ($common + [
                   text("langfuse.observation.type"; "event"),
                   text("langfuse.observation.output"; .text),
                   text("langfuse.observation.metadata.subagent"; .subagent)])})]
      )
    }]
  }]}
