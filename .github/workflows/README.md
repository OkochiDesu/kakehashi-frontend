# .github/workflows/

GitHub Actions のワークフロー本体。18あります。

| ワークフロー | トリガー | 役割 |
| --- | --- | --- |
| [ai-implement.yml](ai-implement.yml) | Issueに「Issue_Workflows実行依頼」ラベルを付ける / `daily-improve.yml` / 手動実行 | Issueの内容をClaude Codeが実装し、PRを作る |
| [ai-review.yml](ai-review.yml) | CIの成功 / 手動実行 | PRをClaudeがレビューし、指摘をコメントする |
| [review-submitted.yml](review-submitted.yml) | PRのレビューの送信 | 次の `ai-fix.yml` を始めるきっかけを作る |
| [ai-fix.yml](ai-fix.yml) | `review-submitted.yml` の成功 / PR の会話欄へのコメント / CI の終了 / 手動実行 | PRの指摘と CI の失敗をClaudeが直し、返信する |
| [pr-conflict-scan.yml](pr-conflict-scan.yml) | `main` への push / PR の CI の開始 / 手動実行 | `main` と競合した PR を探し、AI が作った PR では次の `ai-resolve-conflict.yml` に解消を頼み、ほかの PR ではラベルで知らせる |
| [ai-resolve-conflict.yml](ai-resolve-conflict.yml) | `pr-conflict-scan.yml` が送るイベント（`repository_dispatch`） | 頼まれた PR の競合を Claude が解消する |
| [label-new-issue.yml](label-new-issue.yml) | Issue作成 | 人間が登録したIssueを、最初の状態「Issue_作成中」にする |
| [ci.yml](ci.yml) | すべてのPR（作成、push、下書きの解除） / 手動実行 | スクリプト、ワークフロー、文書を検査する |
| [toolchain-check.yml](toolchain-check.yml) | `mise.toml`/`.devcontainer/**` を変更するPR | 開発環境の定義が壊れていないか確認する |
| [human-tasks.yml](human-tasks.yml) | すべてのPR（本文の編集を含む） | PRの本文の「マージ前に人間がすること」が終わるまで失敗する |
| [report-failures.yml](report-failures.yml) | 毎日9時（日本時間） / 手動実行 | `main` で失敗したワークフローがあれば、Issueを作る |
| [codeql-issues.yml](codeql-issues.yml) | 毎日9時30分（日本時間） / 手動実行 | CodeQL のアラートごとに Issue を作り、アラートが閉じたら Issue も閉じる |
| [daily-improve.yml](daily-improve.yml) | 毎日6時（日本時間） / 手動実行 | Claudeが文書か足りないテストの改善を1つ選んでIssueを作り、`ai-implement.yml` を始める |
| [record-metrics.yml](record-metrics.yml) | `main` への push / 毎日10時（日本時間） / 手動実行 | マージされた PR ごとに、人間の指摘の数や使用量を数え、`metrics` ブランチと Langfuse に記録する |
| [pr-ready.yml](pr-ready.yml) | CI、AI レビュー、自動修正、競合の確認と解消、レビューの送信の終了（PR の作成と push では、競合の確認が動く） / PR の会話欄へのコメント / 手動実行 | CI と AI の作業が終わった PR に「PR_確認待ち」か「PR_確認不要」を付け、影響の小さい PR をマージする。終わった PR のラベルを片付ける |
| [sync-labels.yml](sync-labels.yml) | `.github/labels.yml` を変える PR と、その `main` への push / 手動実行 | GitHub のラベルを、`.github/labels.yml` の一覧に合わせる |
| [project-map.yml](project-map.yml) | `main` への push / 手動実行 | 構成の地図（[docs/map](../../docs/map/README.md)）を作り直し、GitHub Pages に公開する |
| [dependency-cache.yml](dependency-cache.yml) | `main` への push / 毎日5時30分（日本時間） / 手動実行 | CI と Claude のジョブが使うライブラリを、キャッシュに保存する |

流れ、図、設計の理由は、ワークフローごとに [.github/docs/](../docs/README.md) にあります。

## 起動できる人

次の6つのうち、手動の実行があるものは、リポジトリの持ち主だけが動かせます。

| ワークフロー | 自動で動く条件 |
| --- | --- |
| `ai-implement.yml` | リポジトリの持ち主が「Issue_Workflows実行依頼」ラベルを付けた。または、`daily-improve.yml` が Issue を作った |
| `daily-improve.yml` | 毎日6時になった |
| `ai-review.yml` | リポジトリの持ち主か `kakehashi-ai[bot]` が push した PR で、CI が成功した |
| `ai-fix.yml` | リポジトリの持ち主か `kakehashi-reviewer[bot]` が、PR にレビューを書いた |
| `pr-conflict-scan.yml` | `main` に push された。または、このリポジトリのブランチから作った PR の CI が始まった |
| `ai-resolve-conflict.yml` | `pr-conflict-scan.yml` がイベントを送った。ほかの人や App が送ったイベントでは動かない |

- **ラベルを付ける前に**: Issue の本文に、Claude への不審な指示がないか確かめてください。ほかの人や AI が作った Issue も、持ち主がラベルを付けると動きます。
- **Issue を作れる人**: リポジトリの設定で、招待した人だけに制限しています（[設定の場所](../../docs/notes/repository-access.md)）。
- **ほかの人が書いたレビュー**: `ai-fix.yml` は動かず、その文章は Claude に渡りません。
- **競合の解消で Claude が動く PR**: 条件は[競合の解消の説明](../docs/conflict.md)にあります。ほかの PR には、ラベルとコメントで知らせるだけです。
