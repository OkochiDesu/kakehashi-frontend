# .github/workflows/

GitHub Actions のワークフロー本体。19あります。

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
| [pr-ready.yml](pr-ready.yml) | CI、AI レビュー、自動修正、競合の確認と解消、レビューの送信の終了（PR の作成と push では、競合の確認が動く） / PR の会話欄へのコメント / 手動実行 | 人間がレビューしてよい PR に「PR_確認待ち」ラベルと、確認が要るかどうかの判定のラベルを付ける |
| [sync-labels.yml](sync-labels.yml) | `.github/labels.yml` を変える PR と、その `main` への push / 手動実行 | GitHub のラベルを、`.github/labels.yml` の一覧に合わせる |
| [project-map.yml](project-map.yml) | `main` への push / 手動実行 | 構成の地図（[docs/map](../../docs/map/README.md)）を作り直し、GitHub Pages に公開する |
| [dependency-cache.yml](dependency-cache.yml) | `main` への push / 毎日5時30分（日本時間） / 手動実行 | CI と Claude のジョブが使うライブラリを、キャッシュに保存する |

次のワークフローの流れと設計の理由は、長いので [docs/workflows/](../../docs/workflows/README.md) に分けています。

- [自動実装（ai-implement.yml）](../../docs/workflows/ai-implement.md)
- [AI レビュー（ai-review.yml）](../../docs/workflows/ai-review.md)
- [自動修正（ai-fix.yml、review-submitted.yml）](../../docs/workflows/ai-fix.md)
- [競合の解消（pr-conflict-scan.yml、ai-resolve-conflict.yml）](../../docs/workflows/conflict.md)
- [評価の記録（record-metrics.yml）](../../docs/workflows/record-metrics.md)
- [毎日の改善（daily-improve.yml）](../../docs/workflows/daily-improve.md)

## 起動できる人

次の7つのうち、手動の実行があるものは、リポジトリの持ち主だけが動かせます。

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
- **競合の解消で Claude が動く PR**: 条件は[競合の解消の説明](../../docs/workflows/conflict.md)にあります。ほかの PR には、ラベルとコメントで知らせるだけです。

## ci.yml

すべての PR で、次の5つを調べます。途中で失敗しても残りを続けるので、1回で問題がすべて分かります。

| 検査 | 使うもの |
| --- | --- |
| ワークフローの書き方 | [actionlint](https://github.com/rhysd/actionlint)。対応していない書き方は [actionlint.yaml](../actionlint.yaml) で対象から外す |
| シェルスクリプトの書き方 | [shellcheck](https://www.shellcheck.net/) |
| スクリプトの試験 | [scripts/](../scripts/README.md) の各フォルダと `.claude/hooks/` の `tests/test-*.sh` |
| 文書のリンク切れと、`docs/` の目次への載せ忘れ | [check-docs.sh](../scripts/ci/check-docs.sh) |
| アプリのビルドとテスト | `mise run build`。中身のコマンドと開発ツールの版は `mise.toml` に書く（[setup-toolchain](../actions/setup-toolchain/README.md)） |

PR の中のファイルを実行するので、シークレットと書き込みの権限は渡しません。自動実装と自動修正の Claude も、同じ開発ツールで `mise run build` を実行し、成功を確かめてから終えます。

## dependency-cache.yml

CI と Claude のジョブが `mise run build` で使うライブラリ（今は pnpm が保存したもの）を、`main` で保存します。毎回ダウンロードすると、配布元の npm が「アクセスが多すぎる」（429）と断り、変更と関係なく CI が失敗することがあるためです。

| 決めたこと | 理由 |
| --- | --- |
| CI ではなく、`main` で動く専用のワークフローで保存する | PR で保存したキャッシュは、ほかの PR から使えないため |
| PR と Claude のジョブは、取り出すだけにする | PR の変更や Claude が書き換えたものを、ほかの実行に使わせないため |
| `main` へのすべての push で動かし、キャッシュがあれば何もしない | 言語ごとに違うファイルの名前を、ここに書かないため |
| 毎日、キャッシュがあるかを確かめる | 使われないキャッシュや古いキャッシュは、GitHub が消すため |

## human-tasks.yml

PR の本文の「## マージ前に人間がすること」に、チェックの付いていない項目（`- [ ]`）があれば失敗します。このジョブの成功をマージの条件にしているので、作業が終わるまでマージできません。PR の本文を編集したときにも動くので、チェックを付けるとすぐに通ります。

| 決めたこと | 理由 |
| --- | --- |
| `ci.yml` とは分ける | `ci.yml` が失敗すると AI レビューが始まらない。人間の作業が残っている間も、レビューを受けられるようにするため |
| `ci.yml` を、本文の編集では動かさない | 成功のたびに AI レビューが動き直し、実行中のレビューが止まるため |

この検査は、PR の版のスクリプトで動きます。PR の中で検査を書き換えると、作業が残っていても通せるので、設定を変える PR では、この点も人間が確かめます。

## report-failures.yml

毎日9時（日本時間）に、`main` で失敗したワークフローを調べ、ワークフローごとに Issue を作ります。

| 項目 | 内容 |
| --- | --- |
| 調べる範囲 | 直近26時間に終わった実行 |
| 失敗とみなす結果 | `failure`、`startup_failure`、`timed_out` |
| 作る Issue | 「Actions の失敗: <ワークフローの名前>」。担当者はリポジトリの持ち主 |

| 決めたこと | 理由 |
| --- | --- |
| 失敗したときではなく、毎日調べる | `main` での失敗は、PR に知らせが出ないことがあるため。ジョブが動かずに止まる `startup_failure` が、ほかのワークフローのきっかけになるかは確かめていない |
| 失敗の後に成功していれば、Issue を作らない | 人間がすでに直した失敗で、Issue を増やさないため |
| 作られた時刻ではなく、終わった時刻で選ぶ | 毎日の実行のときにまだ動いていた実行が、どの日にも数えられなくなるため |
| 24時間ではなく、26時間を調べる | 毎日の実行が遅れても、前の日に調べた範囲と重なるようにするため |
| 同じワークフローの失敗は、Issue を閉じるまで1つにまとめる | 毎日同じ Issue が増えると、読まれなくなるため。直したら Issue を閉じる |

- 直ったかどうかは、AI に推測させず、同じワークフローが後で成功したかで決めます。途中が skipped（条件に合わず動かなかった）だけのときは、直った証拠にしません。
- Claude は動かさず、利用枠も使いません。Issue には、「Issue_Workflows実行依頼」ラベルを付けないよう書きます。

## codeql-issues.yml

```mermaid
flowchart TD
    T["毎日9時30分 / 手動実行"] --> A["CodeQL のアラートをすべて読む"]
    A --> B{"開いているアラートの\nIssue の状態"}
    B -- ない --> C["Issue を作り、「Issue_確認待ち」を付ける"]
    B -- 「完了」で閉じてから1日以上 --> R["直っていないとコメントし、開き直して「Issue_確認待ち」にする"]
    B -- 開いている、または「対応しない」で閉じた --> N["何もしない"]
    A --> D{"開いている Issue の\nアラートが閉じたか"}
    D -- 直った --> E["理由をコメントし、完了として閉じる"]
    D -- 人間が閉じた --> F["閉じた理由をコメントし、対応しないとして閉じる"]
    C --> H["持ち主が中身を確かめ、「Issue_Workflows実行依頼」を付ける"]
    H --> I["ai-implement.yml が PR を作る"]
```

CodeQL のアラートごとに Issue を作ります。本文は Issue のフォーム（`ai-task.yml`）の見出しに合わせるので、持ち主がラベルを付ければ、そのまま自動実装が直します。決めたことと理由は [infra-0018](../../docs/adr/infra-0018-codeql-alert-issues.md) にあります。

| 決めたこと | 理由 |
| --- | --- |
| 毎日調べる | アラートができたときのイベント（`code_scanning_alert`）は、GitHub Actions のきっかけにできないため。Issue になるまで、最大で1日かかる |
| 目印に加えて、Issue の作成者も確かめる | 公開のリポジトリでは誰でも目印入りの Issue を作れ、それで知らせを止められるため |
| 「完了」で閉じた Issue は、アラートが開いたままなら開き直す | 直したつもりでも、直っていないことがあるため |
| 開き直すのは、閉じてから1日後にする | PR のマージで閉じた直後は、`main` の CodeQL がまだ終わっていないことがあるため |
| 「対応しない」で閉じた Issue は、開き直さない | 人間の判断を残すため |
| Claude に変えさせないファイル（[一覧](../scripts/config-files/filter-config-files.sh)）のアラートは、手元で直すよう書く | 自動実装では変えられないため |

- 重大度にかかわらず、すべてのアラートを Issue にします。直さないアラートは、人間が Security タブで閉じれば、次の実行で Issue も閉じます。
- 同じアラートの Issue は1つだけです。本文の最後の目印（`<!-- codeql-alert:番号 -->`）で見分けます。
- Claude は動かしません。自動実装を始めるかは、持ち主がラベルで決めます。

## pr-ready.yml

人間がレビューしてよい PR に、ラベル「PR_確認待ち」を付けます。PR の一覧をこのラベルで絞ると、今レビューしてよい PR だけが出ます（リンクは [README](../../README.md) の「人間が行うこと」）。

あわせて、確認が要るかどうかの判定のラベルも付けます（[判定の条件](../../docs/workflows/pr-impact.md)）。影響の小さい PR は、`merge` ジョブが自動でマージします（[自動マージの説明](../../docs/workflows/auto-merge.md)）。

### ラベルが付く条件

次をすべて満たす PR に付け、満たさなくなったら外します。

| 条件 | 補足 |
| --- | --- |
| 下書きではない | |
| `main` と競合していない | GitHub が競合を計算し終えていないときは、競合していないとみなす |
| 今の版で、CI が成功している | `ci.yml` のジョブ「check」 |
| 今の版の AI レビューが終わっている | 自動のレビューが上限（2回）に達した PR と、自動実装が作ったばかりの PR（[影響レベル](../../docs/workflows/pr-impact.md#影響レベル)が小のファイルだけのものを除く）も含む。Dependabot の PR は、AI レビューが動かないので待たない |
| AI レビューの指摘に、すべて返信が付いている | 下の「返信が付いている」の決め方を参照 |

「返信が付いている」とみなすのは、次の場合です。

- 行への指摘: 解決済みか、最後に Claude の返信がある
- レビューの本文の指摘: 返信済みを示す HTML コメントがある

Claude の返信とは、`kakehashi-ai` の投稿か、持ち主のアカウントで「Claude Code からの返信です。」から始まる投稿です。

### ラベルの動き

- push すると、競合の確認が終わったとき（目安は1分以内）に、新しい版の CI がまだ成功していないので外れます。CI、AI レビュー、指摘への対応が終わると、また付きます。
- 条件を満たす PR が複数あれば、すべてに付きます。
- GitHub から読み取れなかった PR のラベルは変えず、実行を失敗にします。
- 下書きに戻しただけでは CI が動かないので、次のきっかけ（コメントなど）までラベルが残ります。
- 持ち主と `kakehashi-ai` のほかの人が push した版には、AI レビューが動かないので付きません。持ち主が CI をやり直すか push すると、付くようになります。今は持ち主だけが push する運用なので、この制約を残します。

### 設計の理由

| 決めたこと | 理由 |
| --- | --- |
| 毎回、開いている PR をすべて調べ直す | AI レビューや自動修正の終了（`workflow_run`）からは、どの PR のことかが分からないため。PR は数件なので、短く終わる |
| 下書きを解除したら、CI からやり直す | 下書きの間は AI レビューが飛ばされるため。CI の成功をきっかけに、AI レビューが動く |
| CI などの終了（`workflow_run`）で動かす | `main` の版で動くので、PR の版のワークフローに書き込みをさせずに済むため |
| CI などの開始では動かさない | 判定に使う情報は、終わったときに決まるため。開始でも動かすと、結果の変わらない実行が増え、Actions の一覧でほかの失敗を見つけにくくなる |
| push の後は、`pr-conflict-scan.yml` の終了でラベルを外す | CI の開始で動き、たいてい CI より先に終わるため |
| `pull_request_target` は使わない | 公開リポジトリでは、GitHub が既定でブロックするため |
| `main` への push では、`pr-conflict-scan.yml` の終了を待つ | push の直後は、GitHub が競合を計算し終えていないため |
| 人間の指摘は数えない | 人間がレビューの中で確かめるため |
| PR ではない Issue へのコメントでは、動いている実行を止めない | すぐに終わる実行が、ほかのきっかけの判定を止めないようにするため |

PR のファイルは取り出しません。Claude も動かさず、利用枠は使いません。

## sync-labels.yml

GitHub のラベルを、[.github/labels.yml](../labels.yml) の一覧に合わせます（[ADR infra-0010](../../docs/adr/infra-0010-labels-as-code.md)）。ラベルの名前はワークフローとスクリプトが使うので、ラベルもコードと同じ PR で変え、マージした時点でそろうようにします。

| きっかけ | 動くジョブ | すること |
| --- | --- | --- |
| `.github/labels.yml` かこのワークフローを変える PR | `dry-run` | 作る、直す、名前を変える、消すラベルを、実行ログに出す。ラベルは変えない |
| その `main` への push、`main` での手動の実行 | `sync` | 一覧のとおりに、ラベルを作る、直す、名前を変える。一覧にないラベルは消す |

| 決めたこと | 理由 |
| --- | --- |
| 一覧にないラベルは消す | 一覧が、GitHub のラベルのすべてを表すようにするため |
| 名前を変えるときは、前の名前を `from_name` に書く | 作り直さずに名前を変え、付いている Issue と PR からラベルが外れないようにするため |

- GitHub の画面で作ったラベルも消えるので、ラベルは一覧に足します。Dependabot が付けるラベル（dependencies、github_actions）も、一覧に書いています。
- `from_name` は、名前を変えた後、次の PR で消します。
- コードの中の名前は、CI の [test-sync-labels.sh](../scripts/sync-labels/tests/test-sync-labels.sh) が一覧と比べます。Issue の状態の並びが `set-status.sh` と同じかも調べます。
- Action は [crazy-max/ghaction-github-labeler](https://github.com/crazy-max/ghaction-github-labeler) を使います。一覧は Action が GitHub の API で読むので、リポジトリは取得しません。

## project-map.yml

```mermaid
flowchart LR
    M["main への push"] --> B["build ジョブ\nファイルの中身から地図を作る\n（権限は読み取りだけ）"]
    B -->|地図の HTML だけ| D["deploy ジョブ\nGitHub Pages に公開する"]
```

構成の地図を、マージのたびに作り直して公開します。決めた理由は [infra-0019](../../docs/adr/infra-0019-project-map-pages.md) にあります。

| 決めたこと | 理由 |
| --- | --- |
| 作るジョブと、公開するジョブを分ける | Pages に書き込む権限を、リポジトリのスクリプトを動かすジョブに渡さないため |
| PR では公開しない | 公開するのは `main` の内容だけのため。PR では `test-project-map.sh` が、地図を作れること、シェルと hook に呼び出し元があること、すべてのワークフローが `docs/map/extra.json` の `routes` のどれかに出ていることを確かめる |

`main` の保護の設定を読めないときは、必須の検査の表示だけを省き、ほかは公開します。

## toolchain-check.yml

```mermaid
flowchart LR
    PR["mise.toml / .devcontainer/**\nを変更するPR"] --> J1["actions-toolchainジョブ\nsetup-toolchain action が動くか確認"]
    PR --> J2["devcontainer-buildジョブ\nDockerfileから実際にビルドし\nmise run versionsを確認"]
```

開発環境の定義（開発ツールの版やdevcontainer）を変えたときに、手元の環境が壊れた状態で `main` に入るのを防ぐゲート役です。
