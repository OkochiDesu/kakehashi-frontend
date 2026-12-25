# 競合の解消（pr-conflict-scan.yml と ai-resolve-conflict.yml）

`main` と競合した PR を探す [pr-conflict-scan.yml](../workflows/pr-conflict-scan.yml) と、Claude が解消する [ai-resolve-conflict.yml](../workflows/ai-resolve-conflict.yml) の、流れと設計の理由です。

```mermaid
flowchart TD
    MP(["main への push"]) --> S{"pr-conflict-scan.yml\nジョブ: scan\n(PR へのラベルとコメント)\n競合している PR は?"}
    CIR(["PR の CI（ci.yml）が始まる"]) --> S
    M(["手動実行(pr_number指定)"]) --> S
    S -- "競合していない" --> Clear["ラベル「PR_競合あり」があれば外す"]
    S -- "人間が作った PR、\nClaude に変えさせないファイルを変える PR、\nほかの人が push した版" --> Notice["ラベルを付け、\n理由をコメントに書く"]
    S -- "Dependabot の PR、\nラベルが付いた AI の PR" --> Skip(["何もしない"])
    S -- "AI が作った PR" --> Q["ジョブ: request（PR ごと）\nイベント ai-resolve-conflict を送る\n(PR の番号、版、ブランチ、main の版)"]
    Q -. "repository_dispatch" .-> PP["ai-resolve-conflict.yml\nジョブ: prepare\nイベントの中身を確かめ、\nClaude を動かす列を決める"]
    PP --> R["ジョブ: resolve\n(読み取りのみ)\nmain を取り込み、\nClaude が競合を解消する"]
    R -->|解消した結果のファイルだけを渡す| P["ジョブ: publish\n(kakehashi-ai の権限で書き込む)\n※Claudeは動かさない\n検査して push し、PR に知らせる"]
    P --> CI(["CI → ai-review.yml"])
    P -.解消できなかった.-> Fail["ラベルを付け、\n理由をコメントに書く"]
```

PR が `main` と競合すると、マージできなくなります。そこで、競合を探すワークフローと、解消するワークフローを動かします。

| ワークフロー | 役割 |
| --- | --- |
| `pr-conflict-scan.yml` | 競合した PR を探し、AI に解消させるかを決める |
| `ai-resolve-conflict.yml` | 頼まれた PR の競合を、Claude が解消する |

決めた理由は、[infra-0011](../../docs/adr/infra-0011-ai-resolve-conflict.md)（競合の解消）と [infra-0015](../../docs/adr/infra-0015-resolve-conflict-dispatch.md)（2つに分けること）にあります。

## PR ごとの対応

| PR | すること |
| --- | --- |
| AI が解消する PR（下の条件をすべて満たす） | Claude が `main` を取り込んで解消し、merge のコミットを push する。解消した内容を PR のコメントに書く |
| 条件を満たさない PR | ラベル「PR_競合あり」を付け、AI が解消しない理由をコメントに書く |
| Dependabot の PR | 何もしない。Dependabot が自分で rebase する |

AI が解消する条件は、次の3つです。

- `kakehashi-ai[bot]` が作った
- Claude への制限を決めるファイル（`.github/workflows/`、`.claude/settings.json` など）を変えない。ほかの設定は変えてよい（[infra-0020](../../docs/adr/infra-0020-ai-config-changes.md)）
- 今の版を、リポジトリの持ち主か `kakehashi-ai[bot]` が push した

Claude が解消している間は、PR に「PR_AI修正中」が付きます（[付け外しの仕組み](pr-ready.md#ai-が作業中のラベル)）。

## AI が解消できなかったとき

ラベル「PR_競合あり」を付け、理由をコメントに書きます。次の場合です。

- Claude が、解消できないと答えた
- 競合の印が残っていた
- Claude への制限を決めるファイルか、競合していない設定のファイルを書き換えていた
- push が拒否された
- 途中で止まった

ラベルが付いている間は、`main` が進んでも自動ではやり直しません。やり直すときは、Actions の「PR - Conflict scan」の「Run workflow」に PR の番号を入力します。競合がなくなると、ラベルは外れます。

## 設計の理由

### 2つのワークフローのつなぎ方

| 決めたこと | 理由 |
| --- | --- |
| イベント（`repository_dispatch`）だけでつなぐ | claude-code-action は、`main` への push で始まった実行に対応していない（`Unsupported event type: push` で止まる）。`repository_dispatch` なら動く |
| 受け付けるのは、`github-actions[bot]` が送ったイベントだけ | このリポジトリのワークフローが、標準のトークンで送ったものに限るため |

- 2つが共有するのは、イベントの名前（`ai-resolve-conflict`）、中身（`pr`、`sha`、`branch`、`main`）、ラベルの名前だけです。食い違いは `test-pr-conflict-scan.sh` が見つけます。
- どの PR を解消させるかは、探す側だけが決めます。解消する側は PR を選び直さず、イベントの中身の形だけを確かめます。
- `repository_dispatch` を送れるのは、リポジトリに書き込める人と App だけです。Claude が動くジョブのトークンは読み取りだけなので、Claude は送れません。

### 競合の探し方

| 決めたこと | 理由 |
| --- | --- |
| `main` への push のたびに、開いている PR をすべて調べる | 競合は、ほとんどが `main` が進んだときに起きるため。競合を知らせる Action（[actions-label-merge-conflict](https://github.com/eps1lon/actions-label-merge-conflict) など）も勧めている |
| PR の CI の開始でも、その PR だけを調べる | PR への push で、競合が生まれるか、なくなることがあるため |
| 10秒おきに6回まで調べ直す | GitHub は問い合わせを受けてから競合を計算するので、初めは分からないことがある。それでも分からなければ、次のきっかけで調べる |
| 専用のラベル「PR_競合あり」で知らせる | Kubernetes の `needs-rebase` などで広く使われている方法。「PR_AI対応不可」は CI と AI レビューの指摘を表し、外れる条件が違うので、分ける |

### 解消の仕方

| 決めたこと | 理由 |
| --- | --- |
| rebase ではなく merge で取り込む | rebase は強制 push が必要で、行への指摘が古い版のものになる。merge なら、コミットと指摘が残り、解消した内容を1つのコミットで見られる |
| 解消できなかった PR は、自動ではやり直さない | `main` が進んでも解消できないことが多く、そのたびに Claude の利用枠を使うため |
| Claude は auto mode で動かす | [自動修正](ai-fix.md)と同じ理由（[infra-0016](../../docs/adr/infra-0016-claude-permission-mode-auto.md)） |

### 安全のための決まり

| 決めたこと | 理由 |
| --- | --- |
| 今の版の CI を始めた人を確かめる | Claude は `mise run build` で PR のビルドスクリプトを実行し、そのジョブには Claude のトークンがあるため。`ai-review.yml` と `ai-fix.yml` も同じ条件で動く |
| Claude には書き込みをさせない | [自動実装](ai-implement.md)と同じ守り方 |
| push の前に、競合の印と、Claude への制限を決めるファイルを調べる | 印が残ったままの版や、Claude が制限を書き換えた版を push しないため。制限を決めるファイルは、`main` の版と同じかを見る |
| `kakehashi-ai` に workflows の権限を足さない | 足すと、`kakehashi-ai` のトークンでワークフローを書き換えられるため。`.github/workflows/` の変更を取り込んで push が拒否されたら、人間に知らせる |

### 同時に動いたとき

| 決めたこと | 理由 |
| --- | --- |
| 探す側は、全体で1つずつ動かす | ラベルの付け外しが重ならないようにするため |
| 解消する側は、PR ごとに1つずつ動かす | 同じ PR を二重に解消しないため |
| 解消の途中で新しい push があれば、上書きせずに止める | ほかの変更を消さないため。新しい版の CI が始まると、もう一度調べる |

- 順番を待つ間に、前の実行の push などで PR が進んでいれば、Claude を動かさずに終えます。
- Claude を動かす `resolve` は、自動実装と自動修正と合わせて、`CLAUDE_MAX_PARALLEL` の件数まで同時に動きます。
