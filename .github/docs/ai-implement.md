# 自動実装（ai-implement.yml）

Issue に「Issue_Workflows実行依頼」ラベルを付けると、Claude が実装して PR を作る [ai-implement.yml](../workflows/ai-implement.yml) の、流れと設計の理由です。

```mermaid
flowchart TD
    Start(["「Issue_Workflows実行依頼」ラベルが付く\nor 手動実行(issue_number指定)\nor 毎日の改善"]) --> B0{"起動できる人?"}
    B0 -- はい --> A0{"ジョブ: start\n(issues: write)\n開いている PR がなく、\n1分以内にラベルが\n外されていない?"}
    A0 -- いいえ --> Skip
    A0 -- はい --> A1["ラベルを「Issue_Workflows実行中」にする"]
    A1 --> B1
    B0 -- いいえ --> Skip(["動かさない"])

    subgraph job1["ジョブ: implement\n(contents/issues: read のみ)"]
        direction TB
        B1["リポジトリを取得する\n(認証情報を残さない)"] --> B2["Issueのtitle/bodyを読み込む"]
        B2 --> B3["Claude Code で実装\n（git commit・push・ghコマンド禁止）"]
        B3 --> B5["別の Claude が変更を確かめる\n（読むだけ。最大2往復）"]
        B5 -->|"直した（1回まで）"| B5
        B5 --> B4["トークンが含まれていないか調べ、\n変更内容と要約を保存"]
    end

    B4 -->|ファイルだけを渡す| C1

    subgraph job2["ジョブ: publish\n(GitHub App の権限で書き込む)\n※Claudeは動かさない"]
        direction TB
        C1["変更内容と要約を受け取る"] --> C2{"変更はある?"}
        C2 -- なし --> C3["Issueにコメント"]
        C2 -- あり --> C4{"Claude に変えさせない\nファイルの変更を含む?"}
        C4 -- いいえ --> C5["コミットしてpush\n→ PRを作成"]
        C3 --> C6{"確認が必要な点の\nファイルがある?"}
        C5 --> C6
        C6 -- はい --> C7["1ファイルごとにIssueを作成し、\nPR（なければ元のIssue）で知らせる"]
        C6 -- いいえ --> End1(["終了"])
        C7 --> End1
    end

    job2 --> Fin["ジョブ: finish\n(issues: write)\nラベルを「Issue_PR作成済み」\n「Issue_引き継ぎ済み」\n「Issue_確認待ち」のどれかにする。\n引き継いだIssueは閉じる。\n失敗したときはIssueに通知"]
    C4 -- はい --> Fin
    job1 -.失敗時.-> Fin
```

## 設計の理由

### Claude に書き込みをさせない

| 決めたこと | 理由 |
| --- | --- |
| Claude を動かす `implement` のトークンは、読み取り専用にする | `claude-code-action` は、受け取ったトークンを環境変数や git の設定に入れる。Claude の Bash ツールから読めるため |
| GitHub App の秘密鍵は、Claude が動かない `publish` だけに渡す | `git push` や `gh` の禁止を `curl` などで迂回されても、リポジトリに書き込めないようにするため |
| コミット、push、PR の作成、Issue のコメントは、[スクリプト](../scripts/README.md)が行う | 決まった処理だけが書き込むようにするため |

- `implement` から `publish` に渡すのは、変更内容と要約のファイルだけです。
- Claude への制限を決めるファイル（`.github/workflows/`、`.claude/settings.json` など）の変更が含まれていれば、push せずに失敗させ、ファイルの名前を Issue に書きます。ほかの設定は変えられます（[infra-0020](../../docs/adr/infra-0020-ai-config-changes.md)）。

### 始められる人と、付け間違い

| 決めたこと | 理由 |
| --- | --- |
| ラベルを付けた人（手動のときは実行した人）が、許可した人かを確かめる | 許可した人が、Issue を読んでからラベルを付ける運用のため。Issue を書いた人は問わない |
| 毎日の改善（`daily-improve.yml`）の Issue だけは、人間のラベルなしで始める | 人間が PR だけを見ればよいようにするため。GitHub Actions が作り、ラベル「Issue_毎日の改善」が付いた、開いている Issue かを確かめる（[infra-0025](../../docs/adr/infra-0025-daily-improve.md)） |
| ラベルを付けた時点のタイトルと本文を Claude に渡す | 後から Issue を書き換えられても、影響しないようにするため |
| 1分待ってから始める | 始まると Claude の利用枠を使い、不要な PR もできるため。待つ間にラベルを外せば始まらない |
| その Issue から作った PR が開いていれば、始めない | 同じ Issue の PR が重ならないようにするため |

- 確かめるのは、`start` と `implement` ジョブの `if` です。`claude-code-action` も、書き込み権限があるかを確かめます。
- 手動の実行では、`implement` が動いた時点の内容を読みます。

### トークンを漏らさない

| 決めたこと | 理由 |
| --- | --- |
| Environment を `ai-implement` と `ai-publish` に分ける（[作り方](../../docs/notes/github-actions.md)） | `main` のワークフローからしか、トークンを読めないようにするため |
| 成果物にトークンが含まれていれば止める | Claude が書いたファイルから漏れるのを防ぐため。`implement` はトークンそのものと形を、`publish` は形だけを探す（[探し方](../scripts/claude-output/find-secrets.sh)） |
| 検査のスクリプトは、Claude が動いた後に GitHub から取り直す | Claude が書き換えたファイルで検査しないため（[infra-0033](../../docs/adr/infra-0033-claude-output-scripts.md)） |

文字を分けて書くなど、形を変えられたトークンは見つけられません。

### PR を出す前のレビュー

経緯を知らない別の Claude（[goldfish-review](../../.claude/agents/goldfish-review.md)）に、依頼と差分だけを渡して見せます。変更を作った Claude は、自分の思い込みに気づきにくいためです。考え方は、Google の [Elephant-Goldfish Model](https://github.com/google/elephant-goldfish-model) を参考にしました。

- 最大2往復です。2回目は、1回目の問題を直したときだけ行います。
- 残った問題は PR に書きます。
- レビュー役は、裏で動かさない設定（`CLAUDE_CODE_DISABLE_BACKGROUND_TASKS`）にします。裏で動かすと、`claude-code-action` が結果を待たずに打ち切るためです。
- テストや、人間の確認の代わりにはなりません。

### 確認用の Issue

Claude が `.ai/followups/` に書いたファイルから、`publish` が1ファイルにつき1つの Issue を作ります（最大5件）。

| 項目 | 内容 |
| --- | --- |
| 書くこと | 判断できなかったこと、今回は対応しなかったこと、範囲外で見つけたバグ |
| 形式 | [followup-issue.md](../followup-issue.md) で決める。足りない見出しがあれば、Issue に書き添える |
| 付くラベル | 「Issue_確認待ち」。人間が内容を見て、実装するかを決める |

ファイルの変更がなく、続きの Issue をすべて作れたときは、元の Issue に「Issue_引き継ぎ済み」を付けて閉じます。同じ作業の Issue が2つ、確認待ちに残らないようにするためです。次の場合は閉じません。

- **続きの Issue を1件でも作れなかったとき**: 閉じると、残りの作業が見えなくなるため
- **Claude が要約を書かずに終わったとき**: 作業が途中で、残りを続きの Issue に書けていない可能性があるため
- **CodeQL のアラートの Issue**: アラートが残っていると、閉じても開き直されるため
- **実行中に「Issue_Workflows実行依頼」を付け直したとき**: 次の実行が、同じ Issue で待っているため
- **元の Issue の本文とラベルを読めなかったとき**: 上の2つに当てはまるかが分からないため

閉じないときは「Issue_確認待ち」に戻します。続きの Issue の一覧は、どの場合も元の Issue にコメントします。

「Issue_Workflows実行依頼」を GitHub App が付けても、実装は始まりません。起動できる人ではないためです。

### 状態のラベル

| 決めたこと | 理由 |
| --- | --- |
| `start` と `finish` が付け替える | Claude を動かす `implement` は、読み取り専用のため |
| `finish` は、失敗や時間切れで止まっても動く | 「Issue_Workflows実行中」のまま残さないため |
| 標準のトークンで付け替える | 付け替えをきっかけに、別の実行が始まらないようにするため |

### 同時に動く数

| 決めたこと | 理由 |
| --- | --- |
| Claude は、`CLAUDE_MAX_PARALLEL` の件数まで同時に動かす（未設定なら1件） | Claude の利用枠を使い切らないため |
| 番号を件数で割った余りで列に分け、同じ列は1件ずつ動かす | `concurrency` には「同時に N 件まで」という指定がないため |
| 同じ Issue の処理は、1つずつ順番に動かす | 前の実行の `finish` が次の実行の状態を上書きしたり、「Issue_作成中」が後から付いたりするため |

- 列は、`ai-fix.yml` と `ai-resolve-conflict.yml` と共通です（[決め方](../scripts/claude-concurrency/choose-concurrency-group.sh)、[設定の仕方](../../docs/notes/github-actions.md)）。
- `label-new-issue.yml` も、同じ Issue の `concurrency` のグループを使います。

### 使用量の記録

実行画面の Summary に、やり取りの回数、レビューの回数、使用量を書きます。上限やモデルを見直すときに使います。
