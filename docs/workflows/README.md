# workflows（ワークフローの詳しい説明）

説明が長いワークフローの、流れと設計の理由を置く場所です。すべてのワークフローの一覧と、短い説明は [.github/workflows/README.md](../../.github/workflows/README.md) にあります。

| ファイル | ワークフロー | どんなときに読むか |
| --- | --- | --- |
| [ai-implement.md](ai-implement.md) | `ai-implement.yml` | Issue から PR を作る仕組みを調べる・変えるとき |
| [ai-review.md](ai-review.md) | `ai-review.yml` | AI レビューの対象、回数、重大度の決め方を調べる・変えるとき |
| [ai-fix.md](ai-fix.md) | `ai-fix.yml`、`review-submitted.yml` | 指摘や CI の失敗を AI が直す条件を調べる・変えるとき |
| [conflict.md](conflict.md) | `pr-conflict-scan.yml`、`ai-resolve-conflict.yml` | `main` との競合を AI が解消する条件を調べる・変えるとき |
| [pr-impact.md](pr-impact.md) | `pr-ready.yml` | 人間の確認が要るかどうかの判定の条件と、影響レベルの分け方を調べる・変えるとき |
| [auto-merge.md](auto-merge.md) | `pr-ready.yml` | 影響の小さい PR の自動マージを始める・止める・再開するとき |
| [record-metrics.md](record-metrics.md) | `record-metrics.yml` | AI の作業の評価に使う数字の、数え方と記録先を調べる・変えるとき |
| [daily-improve.md](daily-improve.md) | `daily-improve.yml` | 毎日の改善で AI に頼む範囲を調べる・変えるとき、止めるとき |

ワークフローの動きを変えたら、ここの説明も同じ PR で直します。ファイルを足すのは、`.github/workflows/README.md` の節が長くなり、分けたほうが読みやすいときだけです。
