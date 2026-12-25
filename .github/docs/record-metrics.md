# 評価の記録（record-metrics.yml）

マージされた PR ごとに、AI の作業の評価に使う数字を記録する [record-metrics.yml](../workflows/record-metrics.yml) の、流れ、数え方、設計の理由です。

```mermaid
flowchart TD
    C["Claude を動かす4つのワークフロー"] -->|"使用量のファイル\n（成果物、30日）"| A
    G["GitHub の PR、CI、返信"] --> A["ジョブ: collect\n(読み取りのみ)\nPR ごとに数える"]
    T(["main への push（マージのたび）\nor 毎日10時\nor 手動実行"]) --> A
    A -->|"数字と、暗号化した文章"| L["ジョブ: send\n(Langfuse の鍵、文章を開く鍵)\n文章を開き、Langfuse に送る"]
    L -->|"すべて送れたときだけ"| S["ジョブ: save\n文章を除き、metrics ブランチに残す"]
```

## 数え方

`kakehashi-ai[bot]` が作った PR だけを数えます。

| 名前 | 数えるもの |
| --- | --- |
| `made_by` | 自動実装の PR なら `auto`、手元の Claude の PR なら `local` |
| `human_findings` | 人間の指摘の数。人間のコメントの後に、AI がコミットを書いて返信したもの |
| `human_questions` | 人間のコメントのうち、ファイルを変えなかったもの |
| `ai_findings` | AI レビューが、行かファイルに付けた指摘の数 |
| `first_ci_passed` | PR を作った後の最初の CI が成功したか。やり直した CI は、1回目の結果を使う |
| `judged_human_review_needed` | [確認が要るかどうかの判定](pr-impact.md)。一度でも `PR_確認不要` が付くか、自動でマージしたら `false`、`PR_確認待ち` だけなら `true` |
| `fix_pushes` | 自動修正が push した回数 |
| `ai_questions` | AI が「確認させてください」と返して止まった回数 |
| `manual_commits` | 人間のコミットと、自動実装の PR を手元の Claude が直したコミットの数 |
| `hours` | かかった時間。自動実装は Issue の登録から、手元は PR の作成から、マージまで |
| `usage`、`cost_usd` | Claude の使用量。API の料金に換算した額で、実際の請求ではない |

### Langfuse での見え方

「Tracing」の一覧に、1つの PR が「PR #99」のような名前で1行ずつ並びます。開くと、Input に PR と Issue へのリンク、Output に上の表の数字が出ます。Claude が GitHub Actions で動いた PR では、その下に、動いた順にワークフローの名前が並びます。

### 使った道具の記録

`usage` の `tools` に、GitHub Actions の Claude が使った道具を、使った順に1回ずつ残します。悪くなった原因を調べるときに使います。

| 名前 | 内容 |
| --- | --- |
| `name` | 道具の名前。`Read`、`Edit`、`Bash` など |
| `command` | `Bash` のときだけ、コマンドの最初の1語。`git`、`mise` など |
| `agent` | `Agent` のときだけ、呼び出した別の Claude の種類。`goldfish-review` など |
| `subagent` | レビュー役など、呼び出された別の Claude が使ったか |
| `parent` | 別の Claude が使ったとき、その Claude を呼び出した道具の番号（`tools` の何番目か。0 から） |
| `status` | `ok`、`error`（失敗）、`denied`（許可されなかった）、`unknown`（結果が残っていない） |
| `started_at`、`ended_at` | 使い始めと終わりの時刻 |

- 名前とコマンドは、[usage.jq](../scripts/claude-output/usage.jq) に書いた一覧にあるものだけを残し、ほかは `other` にします。引数、ファイルの名前と中身、返答は、ここには残しません（次の「やり取りの文章の記録」）。
- Langfuse では、別の Claude が使った道具と返答が、その Claude を呼び出した「Agent: goldfish-review」のような区間の下に並びます。`parent` がない古い記録は、ワークフローの名前の区間に直接並びます。
- 1回の実行につき、最初の300回までを残します。
- `tools` がない記録は、この項目を足す前のものです。Langfuse にも、道具の回数を 0 とは送りません。

### やり取りの文章の記録

Claude とのやり取りを、Langfuse でだけ読めます。GitHub には、開ける鍵がないと読めない形で残ります。残るのは、使用量の成果物に30日と、`collect` ジョブの成果物 `metrics` に、数えてから7日です。

| 残すもの | Langfuse で見る場所 |
| --- | --- |
| プロンプト | ワークフローの名前の区間の Input |
| 最後の返答 | ワークフローの名前の区間の Output |
| 途中の返答 | 「返答」の区間の Output |
| 別の Claude が返した文章 | 「Agent」の区間の Output |
| コマンドの全文、読み書きしたファイルの名前、検索の言葉、別の Claude への指示 | 道具の区間の Input |

- ファイルの中身と、コマンドの出力は残しません。量が多く、秘密の値が混ざりやすいためです。
- トークンや秘密鍵のような文字列が1つでもあれば、その実行の文章はすべて残しません。
- 長い文章は途中で切ります。送るデータが 4MB を超えるときは、その PR の文章を外し、まだ超えれば道具の一覧も外して送ります。
- 送り直しは、30日以内に行います。過ぎると、暗号化した文章が消えています。

暗号化に使う証明書と、開ける鍵の作り方は、[docs/notes/github-actions.md](../../docs/notes/github-actions.md#やり取りの文章を開く鍵) にあります。

### 比べるときの注意

- `judged_human_review_needed` が `false` で、`human_findings` が1以上の PR は、確認不要という判定が外れたものです。
- `judged_human_review_needed` が `false` で、`manual_commits` だけが1以上の PR は、「PR_確認不要」が付いた後に手直しのコミットがあるときだけ、判定の外れに数えます。`manual_commits` には付く前の手直しも入るので、順番は PR の画面で確かめます。
- `auto` と `local` は分けて比べます。手元の PR は会話の中で直してから作るので、指摘が少なく出るためです。
- 使用量に、手元の Claude の分は入りません。数えられなかった項目は、0 ではなく空（`null`）にします。

## 設計の理由

| 決めたこと | 理由 |
| --- | --- |
| Claude の動きを直接送らず、後から別のジョブで送る | Langfuse の鍵を、Claude が動くジョブに渡さないため（[infra-0022](../../docs/adr/infra-0022-record-tool-usage.md)） |
| `metrics` ブランチにも残す | Langfuse の無料の範囲で見られるのは30日分のため。使用量の成果物も30日で消える |
| Langfuse に送れた後で、`metrics` ブランチに残す | 先に残すと記録済みになり、送れなかった PR を次の実行が数えないため |
| 書き込みと送信のジョブを分ける | リポジトリに書き込む権限と、Langfuse の鍵を、同じジョブに持たせないため |
| 道具の記録は、Claude が動き終わった後に作り、別のジョブが送る | 鍵を Claude のジョブに渡さずに、細かい動きも見られるようにするため。鍵をログで伏せ字にしても、形を変えて出すことや、外部に直接送ることは防げない |
| 文章を暗号化して渡す | リポジトリが公開で、成果物は GitHub にログインしていれば誰でも取れるため |
| マージのたびに数える | AI の動きが想定と違うことに早く気づき、設定や指示を直した効果もすぐに確かめるため（[infra-0022](../../docs/adr/infra-0022-record-tool-usage.md)） |
| PR のイベントではなく、`main` への push で動かす | PR のイベントで動くワークフローは PR の版を使うので、`main` に限った Environment の鍵を使えないため |
| 毎日10時にも動かす | マージのときの実行が失敗したときや、検索への反映が遅れたときに、記録していない PR を拾うため |

## 手動で動かすとき

Actions の「PR - Record metrics」の「Run workflow」を使います。

| したいこと | `days` | `resend` |
| --- | --- | --- |
| 過去の PR をまとめて記録する | `400` | オフ |
| 数え方を変えた後に、記録し直す | 直したい日数 | オン |

数え直しても、`metrics` ブランチの使用量は消えません。記録済みの使用量と、残っている成果物を合わせ、同じものは1回だけ数えます。

`judged_human_review_needed` は、最初に記録した値を残します。ラベルの付け方が変わっても、当時の判定を比べられるようにするためです。
