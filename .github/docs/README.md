# .github/docs/（ワークフローの説明）

ワークフローの流れ、図、設計の理由、使い方を置く場所です。すべてのワークフローの一覧（トリガーと役割）は [workflows/README.md](../workflows/README.md)、Issue と PR のラベルは [status.md](../status.md) にあります。

| ファイル | ワークフロー | どんなときに読むか |
| --- | --- | --- |
| [ai-implement.md](ai-implement.md) | `ai-implement.yml` | Issue から PR を作る仕組みを調べる・変えるとき |
| [ai-review.md](ai-review.md) | `ai-review.yml` | AI レビューの対象、回数、重大度の決め方を調べる・変えるとき |
| [ai-fix.md](ai-fix.md) | `ai-fix.yml`、`review-submitted.yml` | 指摘や CI の失敗を AI が直す条件を調べる・変えるとき |
| [conflict.md](conflict.md) | `pr-conflict-scan.yml`、`ai-resolve-conflict.yml` | `main` との競合を AI が解消する条件を調べる・変えるとき |
| [pr-ready.md](pr-ready.md) | `pr-ready.yml` | 「PR_確認待ち」か「PR_確認不要」が付く条件と、外れる時期を調べる・変えるとき |
| [pr-impact.md](pr-impact.md) | `pr-ready.yml` | 人間の確認が要るかどうかの判定の条件と、影響レベルの分け方を調べる・変えるとき |
| [auto-merge.md](auto-merge.md) | `pr-ready.yml` | 影響の小さい PR の自動マージを始める・止める・再開するとき |
| [record-metrics.md](record-metrics.md) | `record-metrics.yml` | AI の作業の評価に使う数字の、数え方と記録先を調べる・変えるとき |
| [daily-improve.md](daily-improve.md) | `daily-improve.yml` | 毎日の改善で AI に頼む範囲を調べる・変えるとき、止めるとき |
| [ci.md](ci.md) | `ci.yml` | CI が何を検査するかを調べる・変えるとき |
| [toolchain-check.md](toolchain-check.md) | `toolchain-check.yml` | 開発環境の定義を変えるとき |
| [dependency-cache.md](dependency-cache.md) | `dependency-cache.yml` | ライブラリのキャッシュの保存と取り出しを調べる・変えるとき |
| [human-tasks.md](human-tasks.md) | `human-tasks.yml` | PR の「マージ前に人間がすること」の検査を調べる・変えるとき |
| [report-failures.md](report-failures.md) | `report-failures.yml` | 「Actions の失敗」の Issue が作られる条件を調べる・変えるとき |
| [codeql-issues.md](codeql-issues.md) | `codeql-issues.yml` | CodeQL のアラートの Issue が作られる・閉じる条件を調べる・変えるとき |
| [sync-labels.md](sync-labels.md) | `sync-labels.yml` | ラベルを足す・消す・名前を変えるとき |
| [project-map.md](project-map.md) | `project-map.yml` | 構成の地図の公開の仕方を調べる・変えるとき |

ワークフローの動きを変えたら、ここの説明も同じ PR で直します。ワークフローを足したら、図や設計の理由があるときだけファイルを作り、この表に載せます。
