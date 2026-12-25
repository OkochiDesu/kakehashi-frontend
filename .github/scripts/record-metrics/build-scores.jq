# 1つの PR の数字を、Langfuse の点数（score）の一覧にする。send-metrics.sh が呼び出す。
# 入力: summarize-pr.jq が書いた JSON。引数: $trace（トレースの番号）
# 数えられなかった項目（null）は送らない。0 と区別するため

. as $pr
| [ "human_findings", "human_questions", "ai_findings", "first_ci_passed", "judged_human_review_needed", "fix_pushes", "ai_questions", "manual_commits", "hours", "cost_usd" ]
| map(. as $name | $pr[$name] | select(. != null)
    | {id: "\($trace)-\($name)", traceId: $trace, name: $name, environment: "github", timestamp: $pr.merged_at}
      + if type == "boolean" then {value: (if . then 1 else 0 end), dataType: "BOOLEAN"} else {value: ., dataType: "NUMERIC"} end)
