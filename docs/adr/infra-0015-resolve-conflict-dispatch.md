# infra-0015: 競合を探すワークフローと、Claude が解消するワークフローを分け、repository_dispatch だけでつなぐ

- 状態: 承認
- 日付: 2026-12-22

## 決めたこと

[infra-0011](infra-0011-ai-resolve-conflict.md) の仕組みを、2つのワークフローに分けます。

- `pr-conflict-scan.yml`: `main` への push、PR の CI の開始、手動の実行で動きます。競合している PR を探し、ラベルを付け外しし、AI に解消させる PR ごとに、イベント `ai-resolve-conflict` を `repository_dispatch` で送ります。
- `ai-resolve-conflict.yml`: そのイベントでだけ動きます。Claude が競合を解消し、`kakehashi-ai` が push します。

2つが共有するのは、イベントの名前と中身（`pr`、`sha`、`branch`、`main`）とラベルの名前だけです。

- どの PR を解消させるかは、探す側だけが決めます。解消する側は、イベントの中身の形を確かめるだけです。
- Claude を動かす列（`CLAUDE_MAX_PARALLEL`）は、解消する側が決めます。
- 解消する側は、送った人が `github-actions[bot]`（このリポジトリのワークフローの標準のトークン）のイベントだけを受け付けます。
- 2つの間の食い違いは、`test-pr-conflict-scan.sh` が CI で見つけます。

仕組みは[ワークフローの説明](../../.github/docs/conflict.md)にあります。

## 背景

#72 をマージした後、競合した #74 で、Claude が解消するステップが `Action failed with error: Unsupported event type: push` で止まりました。

- claude-code-action が対応しているきっかけは、PR と Issue の操作のほかに、`workflow_dispatch`、`repository_dispatch`、`schedule`、`workflow_run` です（v1、コミット `bbf0250` の `src/github/context.ts`）。`push` には対応していません。
- 競合は、ほとんどが `main` が進んだとき（`main` への push）に起きます。そのため、マージした後の解消は毎回失敗していました。
- それまでは、競合した AI の PR がなく、Claude が解消するステップが一度も動いていなかったので、気づきませんでした。

## 検討した選択肢

| 選択肢 | 良い点 | 悪い点 | 結果 |
| --- | --- | --- | --- |
| 2つのワークフローに分け、`repository_dispatch` でつなぐ | 送る側は、受ける側のファイル名も入力の形も知らない。どちらかを変えても、イベントの名前と中身が同じなら、もう一方は直さずに済む。解消は PR ごとの実行になり、ログも PR ごとに分かれる | ファイルが1つ増える。つながりは動かすまで見えないので、食い違いを見つける試験が要る。イベントを送るジョブに、`contents` への書き込みが要る | 採用 |
| 1つのファイルのまま、探すジョブが PR ごとに自分自身を `workflow_dispatch` で動かす | ファイルが増えない | 探す処理が、自分のファイル名と入力の形を知る必要がある。人間がやり直すための手動の実行と、自動のきっかけが同じ入力に混ざる | 不採用 |
| 2つに分け、`workflow_run`（探す側の終了）でつなぐ | 送る側にイベントを送る権限がいらない | どの PR を解消するかを、成果物のファイルで渡す必要があり、受ける側が送る側の実行と成果物の形を知る。1回の実行ですべての PR を扱う | 不採用 |
| `main` への push をきっかけから外す | 変更が少ない | `main` が進んで生まれた競合に、次に PR へ push するまで気づけない。マージした後の競合は、ほとんどがこの場面 | 不採用 |

## 影響

- `repository_dispatch` を送れるのは、リポジトリに書き込める人と App です（持ち主、`kakehashi-ai`、ワークフローの標準のトークン）。解消する側は、送った人が `github-actions[bot]` のイベントだけを受け付けます。Claude が動くジョブのトークンは読み取りだけなので、Claude はイベントを送れません。
- claude-code-action は、`repository_dispatch` では、PR の信用の確認（`restrict_untrusted_prs`）と、実行した人の書き込み権限の確認をしません（`src/entrypoints/run.ts`）。PR を選ぶ確認（AI が作った PR か、設定を変えないか、今の版を誰が push したか）は、今までどおり探す側のスクリプトが行います。
- 実行した人が `github-actions[bot]` になるので、claude-code-action の `allowed_bots` を `kakehashi-ai` から `github-actions` に変えます。
- 解消できなかった PR をやり直す手動の実行は、「PR - Conflict resolve (AI)」から「PR - Conflict scan」に移ります。
- GitHub 上で、イベントを送って解消する側が動くことは、マージした後でないと確かめられません（未確認）。

## 見直す条件

- claude-code-action が `push` に対応したとき。
- 探す処理か解消する処理を、ほかのワークフローからも使いたくなったとき（イベントの名前と中身を、共通の決めごととして文書にする）。
