# ADR（設計判断の記録）

「何を決めたか」と「なぜ決めたか」を残す場所です。1つの判断を1つのファイルに書きます。

## 一覧

自動化の判断は、[kakehashi-backend](https://github.com/OkochiDesu/kakehashi-backend) から引き継ぎました。引き継いだもの（infra-0028 まで）を読むときは、次の3つに注意します。

- `#80` のような番号は、kakehashi-backend の Issue と PR を指します。
- `./gradlew build` は、このリポジトリでは `mise run build` に当たります。
- 番号が飛んでいるところは、バックエンドだけの判断です。

| 番号 | 判断 | 状態 |
| --- | --- | --- |
| [infra-0001](infra-0001-public-repository.md) | このリポジトリを public に変え、Claude の認証トークンは `main` のワークフローからだけ使えるようにする | 承認 |
| [infra-0002](infra-0002-github-app.md) | Claude の commit、push、PR の作成、コメントには、自分用の GitHub App を使う | 承認 |
| [infra-0004](infra-0004-ai-review.md) | PR の AI レビューは自前のワークフローで行い、指摘は専用の bot が書く | 承認 |
| [infra-0005](infra-0005-ai-fix.md) | PR の指摘には、レビューの送信をきっかけに Claude が自動で対応する | 承認 |
| [infra-0007](infra-0007-ai-fix-pr-comment.md) | PR の会話欄に持ち主が書いたコメントでも、自動修正を始める | 承認 |
| [infra-0008](infra-0008-ai-fix-ci-failure.md) | PR の CI が失敗したら、Claude が自動で直す。直さないときはラベルで知らせる | 承認 |
| [infra-0009](infra-0009-pr-ready-label.md) | 人間がレビューしてよい PR にラベルを付け、ラベルの名前は Issue_ と PR_ で始める | 承認 |
| [infra-0010](infra-0010-labels-as-code.md) | GitHub のラベルを .github/labels.yml で管理し、一覧にないラベルは消す | 承認 |
| [infra-0011](infra-0011-ai-resolve-conflict.md) | PR が main と競合したら、AI が作った PR は Claude が merge で解消し、ほかの PR はラベルで知らせる | 承認 |
| [infra-0012](infra-0012-claude-max-parallel.md) | GitHub Actions で同時に動く Claude の数を、リポジトリの変数 `CLAUDE_MAX_PARALLEL` で変えられるようにする | 承認 |
| [infra-0014](infra-0014-claude-trust-ai-prs.md) | 自動修正では、claude-code-action の PR の信用の確認（restrict_untrusted_prs）を止め、自分のスクリプトの確認だけで動かす | 承認 |
| [infra-0015](infra-0015-resolve-conflict-dispatch.md) | 競合を探すワークフローと、Claude が解消するワークフローを分け、repository_dispatch だけでつなぐ | 承認 |
| [infra-0016](infra-0016-claude-permission-mode-auto.md) | 自動修正と競合の解消では、Claude を auto mode で動かす | 承認 |
| [infra-0017](infra-0017-owner-requests-priority.md) | 持ち主が PR で頼んだことを、AI レビューでは依頼として扱い、自動修正では AI レビューの指摘で取り消さずに持ち主に確かめる | 承認 |
| [infra-0018](infra-0018-codeql-alert-issues.md) | CodeQL のアラートは、毎日調べて、すべて公開の Issue にし、アラートが閉じたら Issue も閉じる | 承認 |
| [infra-0019](infra-0019-project-map-pages.md) | 構成の地図は、マージのたびにファイルの中身から作り直し、GitHub Pages に公開する | 承認 |
| [infra-0020](infra-0020-ai-config-changes.md) | 設定の変更も GitHub Actions の Claude に任せ、Claude への制限を決めるファイルだけを人間側に残す | 承認 |
| [infra-0021](infra-0021-record-metrics.md) | AI の作業の評価は、Claude のジョブから切り離したジョブで、数字だけを Langfuse に送る | 置き換え |
| [infra-0022](infra-0022-record-tool-usage.md) | AI の作業の評価では、数字に加えて Claude が使った道具と、暗号化して渡したやり取りの文章も、別のジョブから Langfuse に送る | 承認 |
| [infra-0023](infra-0023-pr-impact.md) | 人間の確認が要るかどうかを、変えたファイルの種類と AI レビューの結果で判定し、ラベルで残す | 承認 |
| [infra-0025](infra-0025-daily-improve.md) | 毎日1回、AI が直すところを1つ選び、人間のラベルなしで PR まで作る | 承認 |
| [infra-0026](infra-0026-auto-merge.md) | 影響の小さい PR は、マージ専用の GitHub App が、人間の承認なしでマージする | 承認 |
| [infra-0027](infra-0027-setup-repository-script.md) | GitHub の設定は、Terraform ではなく、1つのスクリプトと手順書で別のリポジトリに広げる | 承認 |
| [infra-0028](infra-0028-language-parts.md) | アプリの言語に関わる部分を少数のファイルに集め、次のリポジトリにはコピーして使う | 承認 |
| [infra-0029](infra-0029-nuxt-versions.md) | Node.js は最新の LTS、TypeScript は 6 にし、検査とテストは ESLint、vue-tsc、Vitest で行う | 承認 |
| [infra-0030](infra-0030-review-first-version.md) | 自動実装が作った PR も、最初の版から必ず AI レビューを付ける | 承認 |
| [infra-0031](infra-0031-document-locations.md) | 1つのフォルダだけの説明はそのフォルダに置き、`docs/` には全体に関わる文書だけを置く | 承認 |
| [infra-0032](infra-0032-ai-working-labels.md) | AI がレビューか修正をしている PR に、専用のラベルを付ける | 承認 |
| [infra-0033](infra-0033-claude-output-scripts.md) | Claude の答えを調べる処理を1か所にまとめ、Claude が動いた後に GitHub から取り直して使う | 承認 |

## ファイル名

`<分類>-<4桁の番号>-<英語の短い名前>.md` とします。番号は分類ごとに `0001` から付けます。

| 分類 | 対象 | 例 |
| --- | --- | --- |
| `infra` | 構成の判断。AI、CI、テスト環境、開発環境、リポジトリの設定、デプロイ先 | テスト用の DB をどう用意するか |
| `impl` | 実装の判断。コードの構造、共通処理、ライブラリ | 例外処理をどこに集めるか |

迷ったときは、`src/` のコードの書き方が変わるなら `impl`、それ以外は `infra` にします。

## 書く基準

次の3つをすべて満たす判断は、頼まれていなくても ADR を書きます。1つでも欠けるときは書きません。

| 基準 | 満たす例 | 満たさない例 |
| --- | --- | --- |
| 後から変えるのに手間がかかる（複数のファイルやデータ、ほかの人の作業に影響する） | テスト用の DB の種類、例外処理の共通の形 | 変数名、1か所だけの処理の書き方 |
| 理由を知らない人が見ると「なぜこうしたのか」と疑問に思う | よく使われる方法を、あえて使わない | フレームワークの標準どおりの書き方 |
| ほかの選択肢があり、良い点と悪い点を比べて選んだ | 2つのライブラリを比べて選んだ | Issue で方法が指定されていて、比べていない |

ADR は、その判断を反映した変更と同じ PR に入れ、PR の「見てほしい点」に書きます。

## 状態

| 状態 | 意味 | 一緒に書くこと |
| --- | --- | --- |
| 提案 | まだ決まっていない。基本的に使わない | 決めるために必要なこと |
| 承認 | 決まった。今も有効 | なし |
| 却下 | 検討したが、採用しなかった | 却下した理由 |
| 廃止 | 以前は有効だったが、使わなくなった。代わりの判断はない | 使わなくなった理由 |
| 置き換え | 以前は有効だったが、新しい判断に変わった | 新しい ADR へのリンク |

ADR は最初から「承認」と書いて PR に出します。人間が PR で確認し、マージした時点で確定します。「提案」は、結論が出ていない検討を `main` に残したいときだけ使います。

### PR での確認結果と対応

| 確認結果 | ADR の対応 |
| --- | --- |
| そのまま承認する | 何も変えずにマージする |
| 方針を変えて承認する | 変えた後の方針に書き直し、状態は「承認」のままマージする。元の案は「検討した選択肢」に不採用として残し、変えた理由を書く |
| 採用しないが、理由を残す | 状態を「却下」に変え、理由を書いてマージする。同じ案がまた出そうなときに選ぶ |
| 採用せず、記録も残さない | マージせずに PR を閉じる |

方針を変えたときは、同じ PR にある実装も新しい方針に合わせます。却下したときは、その判断にもとづく実装を PR から取り除きます。

### マージした後に判断を変えるとき

マージした ADR の判断や理由は書き換えません。新しい ADR を作り、古い ADR は状態と「一緒に書くこと」だけを変えて残します。

マージした後でも、判断が変わらない次の修正は認めます。直したときは、判断や理由が変わっていないことを PR に書きます。

- リンクの追加と修正
- ファイル、ラベル、ワークフローなどの名前を変えたときの、名前の書き換え

## ひな形

[template.md](../../.claude/skills/adr/template.md) をコピーして使います。

書くことがない見出しは省きます。進み具合は ADR に書かず、[TODO.md](../TODO.md) や Issue に書きます。

設定の手順や仕組みの説明は [notes](../notes/README.md) に書き、ADR からリンクします。判断の理由は、notes を読まなくても分かるように ADR に書きます。
