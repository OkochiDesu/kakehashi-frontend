# コマンドから、実行されない部分（引用符の中身、コメント、ヒアドキュメントの本文）を除く。
# 引用符の中身は Q に置き換え、コメントとヒアドキュメントの本文は消す。"..." の中の $(...) と `...` は実行されるので残す
# 使い方: awk -f .claude/hooks/strip-text.awk <<< "$command"（require-gh-ai.sh と check-before-post.sh が使う）
  { text = text $0 "\n" }
  END {
    n = length(text); depth = 0; mode = "code"; prev = "\n"; heredocs = 0
    for (i = 1; i <= n; i++) {
      c = substr(text, i, 1); two = substr(text, i, 2)
      if (mode == "single") { if (c == "\047") mode = "code"; continue }
      if (c == "\\") { i++; if (mode == "code" && substr(text, i, 1) != "\n") out = out "_"; prev = "_"; continue }
      if (two == "$(") { stack[++depth] = mode; mode = "code"; out = out "("; prev = "("; i++; continue }
      if (c == "`") {
        if (depth > 0 && stack[depth] ~ /^tick:/) { mode = substr(stack[depth--], 6); if (mode == "code") out = out ")" }
        else { stack[++depth] = "tick:" mode; mode = "code"; out = out "(" }
        prev = "("; continue
      }
      if (mode == "double") { if (c == "\"") mode = "code"; continue }
      if (c == "\047") { mode = "single"; out = out "Q"; prev = "Q"; continue }
      if (c == "\"") { mode = "double"; out = out "Q"; prev = "Q"; continue }
      if (c == "#" && prev ~ /[ \t\n;&|(]/) { while (i < n && substr(text, i + 1, 1) != "\n") i++; continue }
      if (substr(text, i, 3) == "<<<") { out = out "<<<"; i += 2; prev = "<"; continue }
      if (two == "<<" && match(substr(text, i, 200), /^<<-?[ \t]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*["\047]?/)) {
        word = substr(text, i, RLENGTH); i += RLENGTH - 1
        gsub(/[^A-Za-z0-9_]/, "", word); ends[++heredocs] = word; prev = "Q"; continue
      }
      if (c == "(") stack[++depth] = "code"
      if (c == ")" && depth > 0 && stack[depth] !~ /^tick:/) mode = stack[depth--]
      out = out c; prev = c
      if (c == "\n" && heredocs > 0) {
        for (h = 1; h <= heredocs; h++)
          while (i < n) {
            len = index(substr(text, i + 1), "\n"); line = substr(text, i + 1, len - 1); i += len
            sub(/^\t+/, "", line); if (line == ends[h]) break
          }
        heredocs = 0
      }
    }
    printf "%s", out
  }
