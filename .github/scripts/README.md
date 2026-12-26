# .github/scripts/

ワークフローが呼び出すシェルスクリプト（`setup-repository/` だけは、人間が手元で実行します）。ワークフローには順番、権限、シークレットを書き、処理の中身はここに書きます。

## 名前の付け方

- 呼び出すワークフローと同じ名前のフォルダに入れます（例: `ai-implement.yml` → `ai-implement/`）。ワークフローが増えても、名前が重なりません。
- 複数のワークフローが使うスクリプトは、何をするかが分かる名前のフォルダに入れます（例: `claude-concurrency/`）。`shared/` のような、何を共有するのか分からない名前は付けません。
- ファイル名は「何をするか」が分かる、動詞で始まる名前にします（例: `create-pr.sh`）。`run.sh` のような、目的の分からない名前は付けません。
- 試験は `test-<フォルダの名前>.sh` とし、同じフォルダの下の `tests/` に置きます（例: `ai-fix/tests/test-ai-fix.sh`）。試す対象のスクリプトと分け、どれが試験か一目で分かるようにするためです。

## ai-implement/

[ai-implement.yml](../workflows/ai-implement.yml) が使います。

| ファイル | 呼び出すジョブ | 内容 |
| --- | --- | --- |
| [confirm-start.sh](ai-implement/confirm-start.sh) | `start` | ラベルの付け間違いで始まらないように、開いている PR がないか、待つ間にラベルが外されていないかを確かめる |
| [set-status.sh](ai-implement/set-status.sh) | `start`、`finish`、`label-new-issue.yml` | Issue の状態を表すラベルを付け替える |
| [read-issue.sh](ai-implement/read-issue.sh) | `implement`（Claude が動く前） | Issue を読み込む。回答欄が空なら止める |
| [create-pr.sh](ai-implement/create-pr.sh) | `publish` | 変更を検査し、コミットして PR を作る |
| [create-followup-issues.sh](ai-implement/create-followup-issues.sh) | `publish`（`create-pr.sh` から） | Claude の報告から確認用の Issue を作る |
| [test-ai-implement.sh](ai-implement/tests/test-ai-implement.sh) | なし（CI と手元で実行する） | 上の5つと、成果物の検査を試す |

## daily-improve/

[daily-improve.yml](../workflows/daily-improve.yml) が使います。

| ファイル | 呼び出すジョブ | 内容 |
| --- | --- | --- |
| [select-day.sh](daily-improve/select-day.sh) | `select` | 前の改善の Issue が開いていないかを確かめ、前に出した改善の一覧を作る |
| [create-issue.sh](daily-improve/create-issue.sh) | `create` | Claude が選んだ改善が範囲の中かを確かめ、Issue を作って自動実装を始める |
| [test-daily-improve.sh](daily-improve/tests/test-daily-improve.sh) | なし（CI と手元で実行する） | 上の2つと、`ai-implement.yml` との食い違いを試す |

## ai-review/

[ai-review.yml](../workflows/ai-review.yml) が使います。

| ファイル | 呼び出すジョブ | 内容 |
| --- | --- | --- |
| [select-pr.sh](ai-review/select-pr.sh) | `select` | 対象の PR と、レビューする必要があるかを調べる |
| [collect-pr.sh](ai-review/collect-pr.sh) | `review`（Claude が動く前） | 差分、依頼、前の指摘をファイルにまとめる |
| [post-review.sh](ai-review/post-review.sh) | `publish` | 指摘を、差分の行か、ファイル全体へのコメントとして書く。変更していないファイルへの指摘は、レビューの本文に書く。承認はしない |
| [test-ai-review.sh](ai-review/tests/test-ai-review.sh) | なし（CI と手元で実行する） | 上の3つを試す |

## ai-fix/

[ai-fix.yml](../workflows/ai-fix.yml) が使います。

| ファイル | 呼び出すジョブ | 内容 |
| --- | --- | --- |
| [select-findings.sh](ai-fix/select-findings.sh) | `select` | 返信していない指摘を集め、直すかどうか決める |
| [collect-ci-failure.sh](ai-fix/collect-ci-failure.sh) | `select`（`select-findings.sh` から） | CI の失敗を直させるかを決め、失敗したステップとログを1件の指摘にする |
| [apply-fix.sh](ai-fix/apply-fix.sh) | `publish` | 変更を PR のブランチに push し、1件ずつ返信する |
| [test-ai-fix.sh](ai-fix/tests/test-ai-fix.sh) | なし（CI と手元で実行する） | 上の3つと、`ai-implement.yml` との食い違いを試す |

## ai-resolve-conflict/

[ai-resolve-conflict.yml](../workflows/ai-resolve-conflict.yml) が使います。

| ファイル | 呼び出すジョブ | 内容 |
| --- | --- | --- |
| [apply-merge.sh](ai-resolve-conflict/apply-merge.sh) | `publish` | 解消した結果を検査し、`main` を取り込むコミットを push する。解消できなかったときは知らせる |
| [test-ai-resolve-conflict.sh](ai-resolve-conflict/tests/test-ai-resolve-conflict.sh) | なし（CI と手元で実行する） | 上の1つを試す |

## pr-conflict-scan/

[pr-conflict-scan.yml](../workflows/pr-conflict-scan.yml) が使います。

| ファイル | 呼び出すジョブ | 内容 |
| --- | --- | --- |
| [scan-conflicts.sh](pr-conflict-scan/scan-conflicts.sh) | `scan` | 競合している PR を探し、AI に解消させる PR を選ぶ。解消させない PR にはラベルを付けて知らせる |
| [test-pr-conflict-scan.sh](pr-conflict-scan/tests/test-pr-conflict-scan.sh) | なし（CI と手元で実行する） | 上の1つと、`ai-resolve-conflict.yml` との食い違いを試す |

## claude-concurrency/

Claude を動かすジョブの同時実行を決めるスクリプトです。`ai-implement.yml`、`ai-fix.yml`、`ai-resolve-conflict.yml`、`daily-improve.yml` が使います。

| ファイル | 呼び出すところ | 内容 |
| --- | --- | --- |
| [choose-concurrency-group.sh](claude-concurrency/choose-concurrency-group.sh) | `ai-implement.yml` の `start`、`ai-fix.yml` の `select`、`ai-resolve-conflict.yml` の `prepare`、`daily-improve.yml` の `select` | Issue か PR か実行の番号と、リポジトリの変数 `CLAUDE_MAX_PARALLEL` から、Claude を動かすジョブの同時実行の列を決める |
| [test-claude-concurrency.sh](claude-concurrency/tests/test-claude-concurrency.sh) | なし（CI と手元で実行する） | 上のスクリプトと、4つのワークフローが列を使っているかを試す |

## claude-output/

Claude が書いたものを調べ、使用量を記録します。Claude を動かす6つのワークフローが使います。

| ファイル | 呼び出すところ | 内容 |
| --- | --- | --- |
| [find-secrets.sh](claude-output/find-secrets.sh) | 下の3つと、書き込むジョブのスクリプト（`create-pr.sh`、`apply-fix.sh`、`apply-merge.sh`、`post-review.sh`、`create-issue.sh`） | トークンや秘密鍵を探す。探す形は、ここだけに書く |
| [check-handoff.sh](claude-output/check-handoff.sh) | `ai-implement.yml`、`ai-fix.yml`、`ai-resolve-conflict.yml` | 書き込むジョブに渡すファイルと、変更したファイルを調べる |
| [save-result.sh](claude-output/save-result.sh) | `ai-review.yml`、`daily-improve.yml` | Claude の答えを調べてから、ファイルに書く |
| [write-usage.sh](claude-output/write-usage.sh) | `ai-implement.yml`、`ai-review.yml`、`ai-fix.yml`、`ai-resolve-conflict.yml` | 使用量、使った道具、暗号化したやり取りの文章を、ファイルに書く |
| [usage.jq](claude-output/usage.jq)、[transcript.jq](claude-output/transcript.jq) | `write-usage.sh` | 実行の記録から、数字と道具の名前、文章を取り出す |
| [test-claude-output.sh](claude-output/tests/test-claude-output.sh) | なし（CI と手元で実行する） | 上のファイルと、ワークフローでの使い方を試す |

## config-files/

設定のファイルと、GitHub Actions の Claude に変えさせないファイルの一覧です。一覧はここだけに書きます。理由は [infra-0020](../../docs/adr/infra-0020-ai-config-changes.md) にあります。

| ファイル | 呼び出すところ | 内容 |
| --- | --- | --- |
| [filter-config-files.sh](config-files/filter-config-files.sh) | `ai-implement/`、`ai-fix/`、`ai-resolve-conflict/`、`pr-conflict-scan/`、`codeql-issues/` のスクリプト | ファイルの一覧から、当てはまるものだけを選ぶ |
| [test-config-files.sh](config-files/tests/test-config-files.sh) | なし（CI と手元で実行する） | 上のスクリプトと、Claude を動かす3つのワークフローとの食い違いを試す |

## ci/

[ci.yml](../workflows/ci.yml) が使います。

| ファイル | 内容 |
| --- | --- |
| [check-docs.sh](ci/check-docs.sh) | 文書のリンク切れと、`docs/` と `.github/docs/` の目次への載せ忘れを調べる |
| [test-ci.sh](ci/tests/test-ci.sh) | 上のスクリプトを試す |

## human-tasks/

[human-tasks.yml](../workflows/human-tasks.yml) が使います。

| ファイル | 内容 |
| --- | --- |
| [check-human-tasks.sh](human-tasks/check-human-tasks.sh) | PR の本文の「マージ前に人間がすること」に、チェックの付いていない作業がないか調べる |
| [test-human-tasks.sh](human-tasks/tests/test-human-tasks.sh) | 上のスクリプトを試す |

## pr-comments/

PR のコメントを、誰が書いたかと、返信が済んだかで見分けます。`ai-fix/`、`ai-review/`、`pr-ready/`、`pr-impact/`、`record-metrics/` のスクリプトが使います。

| ファイル | 内容 |
| --- | --- |
| [pr-comments.jq](pr-comments/pr-comments.jq) | 持ち主、AI レビュー、Claude の返信、信用しない相手を見分ける式と、返信が済んだかを調べる式 |
| [list-threads.sh](pr-comments/list-threads.sh) | 行への指摘を、やり取りと一緒に、すべて読み取る |
| [test-pr-comments.sh](pr-comments/tests/test-pr-comments.sh) | 上の2つを試す |

## pr-ready/

[pr-ready.yml](../workflows/pr-ready.yml) が使います。

| ファイル | 内容 |
| --- | --- |
| [update-pr-ready.sh](pr-ready/update-pr-ready.sh) | 開いている PR を調べ、CI と AI の作業が終わった PR に、「PR_確認待ち」か「PR_確認不要」を付ける（複数の PR に付く）。条件を満たさなくなった PR からは外す |
| [clear-working-labels.sh](pr-ready/clear-working-labels.sh) | AI の作業が終わった PR から「PR_AIレビュー中」と「PR_AI修正中」を外す。AI を動かす3つのワークフローも使う |
| [test-pr-ready.sh](pr-ready/tests/test-pr-ready.sh) | 上のスクリプトと、ほかのワークフローとの食い違いを試す |

## pr-impact/

人間の確認が要るかどうかを判定し（[条件](../docs/pr-impact.md)）、要らない PR をマージします（[自動マージ](../docs/auto-merge.md)）。

| ファイル | 呼び出すところ | 内容 |
| --- | --- | --- |
| [list-files-to-review.sh](pr-impact/list-files-to-review.sh) | `check-review-needed.sh` | PR が変えたファイルから、人間が確かめるものを選ぶ |
| [files-to-review.jq](pr-impact/files-to-review.jq) | 上のスクリプト、`daily-improve/create-issue.sh` | 影響レベルの分け方 |
| [check-review-needed.sh](pr-impact/check-review-needed.sh) | `pr-ready/update-pr-ready.sh`、`merge-small-prs.sh` | 1つの PR について、人間の確認が要るかを判定する |
| [read-impact-level.sh](pr-impact/read-impact-level.sh) | `update-impact-label.sh`、`label-closed-prs.sh` | PR の影響レベル（小、中、大）を1つ書く |
| [update-impact-label.sh](pr-impact/update-impact-label.sh) | `pr-ready.yml` | 影響レベルのラベルを付け外しする |
| [merge-small-prs.sh](pr-impact/merge-small-prs.sh) | `pr-ready.yml` | 影響の小さい PR をマージする。取り消された PR があれば止まる |
| [close-merged-issues.sh](pr-impact/close-merged-issues.sh) | `pr-ready.yml` | 自動でマージした PR の、元の Issue を閉じる |
| [label-closed-prs.sh](pr-impact/label-closed-prs.sh) | `pr-ready.yml` | 終わった PR のラベルを、影響レベルと、誰がマージしたかだけにする |
| [test-pr-impact.sh](pr-impact/tests/test-pr-impact.sh) | なし（CI と手元で実行する） | 上のスクリプトと、`ai-review.yml` との食い違いを試す |

## sync-labels/

[sync-labels.yml](../workflows/sync-labels.yml) のための試験だけを置きます。ラベルを合わせる処理は、外部の Action が行います。

| ファイル | 内容 |
| --- | --- |
| [test-sync-labels.sh](sync-labels/tests/test-sync-labels.sh) | `.github/labels.yml` の一覧と、コードの中のラベルの名前が食い違わないかを試す |

## report-failures/

[report-failures.yml](../workflows/report-failures.yml) が使います。

| ファイル | 内容 |
| --- | --- |
| [report-failures.sh](report-failures/report-failures.sh) | `main` で失敗したワークフローを調べ、ワークフローごとに Issue を作る |
| [test-report-failures.sh](report-failures/tests/test-report-failures.sh) | 上のスクリプトを試す |

## record-metrics/

[record-metrics.yml](../workflows/record-metrics.yml) が使います。

| ファイル | 呼び出すところ | 内容 |
| --- | --- | --- |
| [collect-metrics.sh](record-metrics/collect-metrics.sh) | `collect` | マージされた PR を集め、1件ずつ数える |
| [summarize-pr.jq](record-metrics/summarize-pr.jq) | `collect-metrics.sh` | PR の1件を、評価に使う数字にまとめる |
| [save-metrics.sh](record-metrics/save-metrics.sh) | `save` | 暗号化した文章を除き、数字を `metrics` ブランチに残す |
| [send-metrics.sh](record-metrics/send-metrics.sh) | `send` | 暗号化した文章を開き、数字と一緒に Langfuse に送る |
| [build-trace.jq](record-metrics/build-trace.jq)、[build-scores.jq](record-metrics/build-scores.jq) | `send-metrics.sh` | 数字と文章を、Langfuse が受け取る形に直す |
| [test-record-metrics.sh](record-metrics/tests/test-record-metrics.sh) | なし（CI と手元で実行する） | 上のファイルを試す |

## codeql-issues/

[codeql-issues.yml](../workflows/codeql-issues.yml) が使います。

| ファイル | 内容 |
| --- | --- |
| [sync-issues.sh](codeql-issues/sync-issues.sh) | CodeQL のアラートごとに Issue を作り、アラートが閉じた Issue を閉じる |
| [test-codeql-issues.sh](codeql-issues/tests/test-codeql-issues.sh) | 上のスクリプトを試す |

## project-map/

[project-map.yml](../workflows/project-map.yml) が使います。

| ファイル | 内容 |
| --- | --- |
| [build-map.sh](project-map/build-map.sh) | リポジトリのファイルから、構成の地図の HTML を作る |
| [collect.jq](project-map/collect.jq) | 上のスクリプトが使う。ファイルの中身から、地図の点と矢印を取り出す |
| [test-project-map.sh](project-map/tests/test-project-map.sh) | 地図を作れることと、`docs/map/extra.json` と `.github/docs/README.md` の表が実際のファイルと食い違わないことを試す。`.github/scripts/`、`.github/actions/`、`.claude/hooks/`、`.claude/scripts/` にどこからも呼ばれていない部品があるとき（手元で実行する `setup-repository.sh` を除く）と、`docs/map/extra.json` の `routes` のどこにも出ていないワークフローがあるときは、失敗する |

## setup-repository/

ワークフローからは呼びません。リポジトリの管理者が手元で実行します。使い方は[別のリポジトリに同じ構成を作る手順](../../docs/notes/new-repository.md#3-スクリプトで設定を作る)にあります。

| ファイル | 内容 |
| --- | --- |
| [setup-repository.sh](setup-repository/setup-repository.sh) | GitHub の設定を、決めた内容と比べる。`--apply` を付けると、違うものを直す。足りないシークレットと変数も表示する |
| [test-setup-repository.sh](setup-repository/tests/test-setup-repository.sh) | 比べるだけのときは何も変えないことと、足りない設定だけを作ることを試す |

## Claude が動いた後の処理

自動実装、自動修正、競合の解消の Claude は、作業フォルダのファイルを書き換えられます。作業フォルダのスクリプトを呼ぶと、検査の中身を変えられているおそれがあります。

- **Claude が動いた後のステップ**: `claude-output/` のスクリプトを GitHub から取り直して使うか、ワークフローに直接書きます（理由は [infra-0033](../../docs/adr/infra-0033-claude-output-scripts.md)）。
- **`publish` ジョブ**: `main` を新しく取り出して動くので、ここのスクリプトをそのまま呼びます。

## 試し方

PR を作ると、CI がすべての試験を実行します。手元で試すときは、次のように実行します。1つだけ試すときは、そのファイルを `bash` で実行します。`gh` を偽のコマンドに置き換えるので、GitHub には何も書き込みません。1分ほどで終わります。

```bash
for test in .github/scripts/*/tests/test-*.sh .claude/hooks/tests/test-*.sh; do
  bash "$test" || echo "失敗: $test"
done
bash .github/scripts/ci/check-docs.sh
```
