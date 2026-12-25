# kakehashi-frontend

Nuxt（TypeScript）で書くフロントエンド。バックエンドは [kakehashi-backend](https://github.com/OkochiDesu/kakehashi-backend) にあります。

GitHub Issue を起点に Claude Code が実装し、人間が PR をレビュー・マージする（影響の小さい PR は自動でマージする）開発フローを採用しています。

初めての人は、[構成の地図](https://okochidesu.github.io/kakehashi-frontend/)を見ると、GitHub の設定、CI、ワークフロー、Claude Code、アプリの関係が分かります（[地図の説明](docs/map/README.md)）。

## ディレクトリ構成

```
.
├── .claude/         Claude Code の共通設定（権限・スキル・hook・スクリプト・特定のファイルを扱うときの案内）
├── .devcontainer/   人間が開発するための VS Code devcontainer 定義
├── .githooks/       git フック（main への直接 push と、種類のないコミットメッセージを止める）
├── .github/         CI/CD と、Issue → AI 実装の自動化ワークフロー
├── app/             画面（ページとコンポーネント）
├── public/          そのまま公開するファイル（favicon など）
├── test/            テスト
├── docs/            開発のルール・TODO・設計判断の記録（ADR）・技術的な備忘録・構成の地図
├── CLAUDE.md        このリポジトリで作業する AI へのルール
├── SECURITY.md      脆弱性を非公開で報告する窓口
├── nuxt.config.ts   Nuxt の設定
├── package.json     使うライブラリと、開発のコマンド（版は pnpm-lock.yaml で固定する）
└── mise.toml        開発ツール（Node.js、pnpm）のバージョンと、ビルドのコマンドの定義
```

各フォルダの詳細は、それぞれの README を参照してください。

- [.devcontainer/README.md](.devcontainer/README.md)
- [.github/README.md](.github/README.md)
- [docs/README.md](docs/README.md)

脆弱性を見つけたときは、公開の Issue に書かず、[SECURITY.md](SECURITY.md) の手順で非公開に報告してください。

## 開発の流れ（HOOTL）：Issue から PR まで

人間は判断だけを行い、実装の途中には入らない進め方（HOOTL: Human-out-of-the-loop）を目指しています。確認の場は PR に集めます。

```mermaid
flowchart TD
    A["人間: Issue を登録\n（Issue_作成中）"] --> S
    A2["手元の Claude Code: 相談した内容を\nIssue に登録（Issue_確認待ち）"] --> S
    S["人間: 内容を確かめ、\n「Issue_Workflows実行依頼」ラベルを付ける"] -->|実装が始まる| D
    RULE["main の CLAUDE.md と\n.claude/ の設定・スキル"] -.読む.-> D
    D["Claude Code が実装\n（Issue のタイトルと本文を読む。\nファイルの作成・編集のみ）"]
    D --> E{"ファイルの変更は\nあった?"}
    E -- いいえ --> F["元の Issue にコメントして終了"]
    E -- はい --> H["スクリプトがコミットして push し、\nPR を作成"]
    H --> CI["CI が検査し、成功したら\n別の Claude がレビューして\n指摘をコメントする（※）"]
    CI --> I{"人間: PR を確認"}
    CI -->|指摘あり| M
    I -- 直してほしい --> C["人間: PR の行にコメントする"]
    C --> M["Claude Code が直して\n1件ずつ返信する"]
    M --> CI
    I -- 問題なし --> N["人間: 承認してマージ\n（元の Issue は自動で閉じる）"]
    D --> J{"確認が必要な点が\nある?"}
    J -- いいえ --> L["何もしない"]
    J -- はい --> K["スクリプトが確認用の Issue を作成\n（Issue_確認待ち）"]
    K --> P{"人間: 対応する?"}
    P -- しない --> Q["人間: Issue を閉じる"]
    P -- する --> R["人間: 回答欄にチェックを付ける"]
    R --> S
```

※ 自動実装が PR を作った直後の1回は、作る前に確かめているため、レビューを省きます。

### 人間が行うこと

| 場面 | 行うこと |
| --- | --- |
| 作業を頼む | Issue を登録し、内容が決まったら「Issue_Workflows実行依頼」ラベルを付ける |
| PR に「PR_確認待ち」ラベルが付いた | 内容を確認し、承認してマージする（[このラベルの PR の一覧](../../pulls?q=is%3Apr+is%3Aopen+label%3APR_%E7%A2%BA%E8%AA%8D%E5%BE%85%E3%81%A1)） |
| PR を確認する | 直してほしいときは、PR の「Files changed」で行にコメントする。自動で直り、返信が付く |
| 「確認させてください」と返信が来た | 同じ場所に答えを返信する |
| PR に「PR_AI対応不可」ラベルが付いた | PR のコメントで理由を確かめ、やり直すか、手元の Claude Code に直すよう頼む |
| PR に「PR_競合あり」ラベルが付いた | PR のコメントで理由を確かめ、手元で `main` を取り込んで解消するか、手元の Claude Code に頼む |
| 自分の指摘が直った | 確かめて「Resolve conversation」を押す |
| 確認用の Issue（「要確認:」）ができた | 対応するなら、回答欄にチェックを付けて「Issue_Workflows実行依頼」ラベルを付ける。対応しないなら閉じる |

ラベルが付く場面と、付かないときにすることは「[PR の状態](#pr-の状態)」にあります。

#### AI が自動で答える範囲

- Claude への制限を決めるファイル（`.github/workflows/`、`.claude/settings.json` など。[一覧と理由](docs/adr/infra-0020-ai-config-changes.md)）を変える PR の指摘は、自動では直しません。ほかの設定を変える PR では、自動で直します。
- 直さない PR には、理由を PR のコメントで知らせます。手元の Claude Code に頼みます。
- PR の会話欄に持ち主が書いたコメントにも、自動で答えます。質問や連絡（お礼など）にも返信が付き、そのたびに Claude の利用枠を使います。

文書の変更など影響の小さい PR は、AI レビューの指摘がなければ、人間の承認なしでマージします。リポジトリの変数 `AUTO_MERGE` が `on` のときだけ動きます（[対象と、取り消し方](docs/workflows/auto-merge.md)）。

### Claude の権限と、従うルール

- Claude Code を動かすジョブには読み取り専用のトークンだけを渡し、`git commit` / `git push` / `gh` コマンドの実行も禁止しています。コミット・push・PR 作成・Issue 操作は、すべて別ジョブのスクリプトが行います（詳細: [自動実装の説明](docs/workflows/ai-implement.md)）。
- PR を出す前に、変更を作った経緯を知らない別の Claude が変更を確かめます（最大2往復）。結果は PR の「別の Claude によるレビュー」に書かれます。
- 手元の Claude Code が作った PR と、後から直した PR は、CI が成功した後に Claude がレビューし、`kakehashi-reviewer[bot]` の名前で指摘を書きます。1つの PR で2回までで、承認はしません（詳細: [AI レビューの説明](docs/workflows/ai-review.md)）。
- 自動実装の Claude は、`main` にある [CLAUDE.md](CLAUDE.md) に従います。マージ前の変更は反映されません。手元の Claude Code は、開いているブランチの CLAUDE.md に従います。

## Issue の使い方

### どこに書くか

| 内容 | 書く場所 |
| --- | --- |
| 新しい作業や、PR と関係のない改善 | 新しい Issue |
| PR の変更を直してほしい | その PR の行へのコメント |

### Issue で頼めること、頼めないこと

| 頼む内容 | Issue | 理由と、代わりの方法 |
| --- | --- | --- |
| 文書の追加や修正 | できる | — |
| コードの追加や修正 | できる | PR を作る前に Claude が、作った後に CI が、ビルドとテストを確かめる |
| 方針が決まっていないこと | できる | 選択肢を確認用の Issue に出してもらい、決めてから実装する |
| 設定（`.github/`、`.claude/`、`CLAUDE.md` など）の変更 | できる | 次の行のファイルを除く。アプリのコードとは、別の Issue に分ける |
| Claude への制限を決めるファイル（`.github/workflows/`、`.claude/settings.json` など）の変更 | できない | Claude が自分への制限を変えられないように、公開前に止める。手元の Claude Code に頼む（[一覧と理由](docs/adr/infra-0020-ai-config-changes.md)） |
| すでにある PR の修正 | できない | 実行するたびに、新しいブランチと PR を作る。その PR の行にコメントする |
| GitHub の設定（シークレット、`main` の保護など） | できない | ファイルの変更しかできない。人間が GitHub の画面で行う |

1つの Issue には、1つの作業だけを書きます。実装には時間とやり取りの回数の上限があり、超えると打ち切られて変更は残らないので、大きな作業は分けます（上限の値は [ai-implement.yml](.github/workflows/ai-implement.yml) の `implement` ジョブの `timeout-minutes` と `--max-turns`）。

### Issue の種類

| 種類 | 作る人 | 最初の状態 |
| --- | --- | --- |
| 作業の依頼 | 人間 | Issue_作成中 |
| 作業の依頼 | 手元の Claude Code。チャットで相談した内容を Issue にする | Issue_確認待ち |
| 確認用（「要確認:」） | スクリプト。Claude が判断できなかったこと、今回は対応しなかったこと、見つけたバグを、1件ずつ Issue にする | Issue_確認待ち |
| 毎日の改善（ラベル「Issue_毎日の改善」） | スクリプト。Claude が毎日1つ選んだ、文書か足りないテストの改善（[仕組み](docs/workflows/daily-improve.md)） | Issue_確認待ち。すぐに実装が始まる |

### Issue の状態

状態は、次の5つのラベルで表します。「Workflows」は GitHub Actions の自動実装のことです。毎日の改善の Issue を除き、登録しただけでは実装は始まりません。**「Issue_Workflows実行依頼」を付けると始まります。** 進む順番は、次の図のとおりです。ラベルは [.github/labels.yml](.github/labels.yml) で管理し、GitHub の画面では作りません。

```mermaid
stateDiagram-v2
    s1: Issue_作成中
    s2: Issue_確認待ち
    s3: Issue_Workflows実行依頼
    s4: Issue_Workflows実行中
    s5: Issue_PR作成済み

    [*] --> s1: 人間が登録
    [*] --> s2: AI が登録
    s1 --> s3: 人間が付ける
    s2 --> s3: 人間が付ける
    s2 --> s4: 毎日の改善
    s3 --> s4: 1分後に自動で始まる
    s4 --> s5: PR ができた
    s4 --> s2: 失敗、変更なし、回答欄が空
    s5 --> s3: PR を閉じて作り直す
    s5 --> [*]: マージすると Issue が閉じる
```

| ラベル | 意味 | 次に行うこと |
| --- | --- | --- |
| `Issue_作成中` | Issue の内容を書いている途中。人間が登録した Issue は、ここから始まる | 書き終えたら「Issue_Workflows実行依頼」を付ける |
| `Issue_確認待ち` | 人間の確認を待っている。AI が登録した Issue は、ここから始まる。実装に失敗したとき、変更がなかったとき、回答欄が空のときも、ここに戻る | 内容を確かめ、「Issue_Workflows実行依頼」を付けるか、Issue を閉じる |
| `Issue_Workflows実行依頼` | 実装の開始を頼んだ | 待つ（自動で始まる） |
| `Issue_Workflows実行中` | 実装している | 待つ |
| `Issue_PR作成済み` | PR ができた | PR を確認する |

- 人間が付けるのは「Issue_Workflows実行依頼」だけです。ほかは自動で付き、前のラベルも自動で外れます。
- 「Issue_Workflows実行依頼」で実装を始められるのは、リポジトリの持ち主だけです。ほかの人が付けても始まりません。
- **間違えて付けたときは、1分以内にラベルを外すと始まりません。** 1分を過ぎたら、Actions の実行画面の「Cancel workflow」で止められます。
- その Issue から作った PR が開いている間は、ラベルを付けても始まりません。作り直すときは、先に PR を閉じます。
- 登録するときに「Issue_Workflows実行依頼」を選ぶと、「Issue_作成中」を経ずに始まります。
- [確認待ちの一覧](../../issues?q=is%3Aissue+is%3Aopen+label%3AIssue_%E7%A2%BA%E8%AA%8D%E5%BE%85%E3%81%A1)に、人間の判断を待っている Issue が出ます。

### PR の状態

PR の状態は、下の表の6つのラベルで表します。どれも自動で付きます。外れるのも自動ですが、取り消した PR の `PR_自動マージ` だけは人間が外します。ラベルがない間は、ふつうは CI か AI（レビューや修正）が作業しているので、人間は待ちます。ただし、次の PR では AI が直さないので、待っても付きません。

- **Claude への制限を決めるファイル（`.github/workflows/` など）を変える PR**: AI レビューの指摘を、AI は直しません（PR に「自動の対応（PR - AI fix）は行いません」のコメントが付きます）。手元の Claude Code に、指摘への対応を頼みます。
- **設定を変える PR で CI が失敗した**: AI は直さず、「PR_AI対応不可」を付けます。手元の Claude Code に頼みます。
- **人間が作った PR で CI が失敗した**: AI は直さず、「PR_AI対応不可」も付けません。手元で直します。
- **`main` と競合している PR**: 付きません。AI が作った PR は、AI が `main` を取り込んで解消します。ほかの PR には「PR_競合あり」が付きます。
- **下書きの PR**: 付きません。レビューしてよくなったら「Ready for review」を押します。

```mermaid
stateDiagram-v2
    work: ラベルなし（CI と AI が作業中）
    ready: PR_確認待ち
    stuck: PR_AI対応不可
    conflict: PR_競合あり

    [*] --> work: PR ができた
    work --> work: CI の失敗か AI の指摘を、AI が直して push
    work --> ready: CI が成功し、AI の指摘すべてに返信が付いた
    work --> stuck: CI の失敗を AI が直せなかった
    stuck --> work: 人間か手元の Claude Code が直して push
    ready --> work: push（人間の指摘を AI が直したときも）
    work --> work: main と競合し、AI が解消して push
    ready --> work: main と競合した
    work --> conflict: main との競合を、AI が解消しなかった
    conflict --> work: 人間か手元の Claude Code が解消して push
    ready --> [*]: 人間が承認してマージ
    ready --> [*]: 影響の小さい PR は自動でマージ
```

| ラベル | 意味 | 次に行うこと |
| --- | --- | --- |
| （なし） | CI か AI が作業している。または、上の AI が直さない PR | 待つ。AI が直さない PR なら、手元の Claude Code に頼む |
| `PR_確認待ち` | CI、AI レビュー、AI の指摘への対応が終わった | 内容を確認し、承認してマージするか、指摘する |
| `PR_影響小` | `PR_確認待ち` と一緒に付く。文書やテストの追加など影響の小さい変更だけで、AI レビューの指摘がない | 自動マージが有効なら、待つ。無効なら `PR_確認待ち` と同じ |
| `PR_自動マージ` | 人間の承認なしで、自動でマージした | 間違いがあれば、PR の「Revert」を押し、できた PR をマージする |
| `PR_要確認` | `PR_確認待ち` と一緒に付く。人間が内容を確かめる必要がある | `PR_確認待ち` と同じ |
| `PR_AI対応不可` | CI の失敗を、AI が直さなかった | PR のコメントで理由を確かめ、やり直すか、手元の Claude Code に直すよう頼む |
| `PR_競合あり` | `main` と競合していて、AI が解消しない | PR のコメントで理由を確かめ、手元で解消するか、手元の Claude Code に頼む |

- **ラベルが外れるとき**: `PR_AI対応不可` は CI が成功したとき、`PR_競合あり` は競合がなくなったときに、自動で外れます。
- **自動マージを再開するとき**: 取り消しの PR ができると、自動マージは全体が止まります。再開するときは、取り消した PR（「Revert」を押した PR）から `PR_自動マージ` を外します（[自動マージの説明](docs/workflows/auto-merge.md)）。
- **競合の解消を AI にやり直させるとき**: Actions の「PR - Conflict scan」の「Run workflow」に、PR の番号を入力します。
- **付く条件の詳細**: CI の失敗は[自動修正の説明](docs/workflows/ai-fix.md)、競合は[競合の解消の説明](docs/workflows/conflict.md)、`PR_影響小` と `PR_要確認` は[判定の説明](docs/workflows/pr-impact.md)にあります。

### 本文とコメントの使い分け

Claude に渡るのは、Issue のタイトルと本文だけです。

- **本文**: 決定した内容を書きます。Claude への指示になります。
- **コメント**: 人間同士の議論や、経緯の記録に使います。決まったことは本文に書き写します。

### 確認用の Issue（「要確認:」）に答えて、実装を始める

1. Issue を開き、「判断してほしいこと」を読む
2. 「回答欄」の選択肢にチェックを付ける（押すだけで保存される）。条件を足すときは、本文を編集して「補足:」の後に書く
3. 「Issue_Workflows実行依頼」ラベルを付ける
4. できた PR を確認する

- 対応しない場合は、ラベルを付けずに Issue を閉じます。
- 回答欄が空のままラベルを付けると、実装は始まらず、理由が Issue にコメントされます。
- Issue の画面の「Assign to Agent」は使いません。この仕組みとは別の、Copilot などに頼むボタンです。

### 実装をやり直す

前の PR が開いていれば閉じ、Issue の本文を直してから、「Issue_Workflows実行依頼」ラベルをもう一度付けます。使われるのは、ラベルを付けた時点の内容です。その後に本文を直しても反映されないので、もう一度ラベルを付けます。

ラベルを付けても始まらないときは、[Actions の「Issue - AI implement」](../../actions/workflows/ai-implement.yml)の「Run workflow」に Issue 番号を入力しても始められます。

## 開発環境

Node.js と pnpm のバージョンは [mise.toml](mise.toml) で定義し、手元の devcontainer と GitHub Actions の両方がこれを参照します（詳細: [.devcontainer/README.md](.devcontainer/README.md)）。

### ビルドとテスト

リポジトリの一番上で、次のコマンドを実行します。CI と同じ検査を、すべて行います。

```
mise run build
```

1つずつ動かすときは、次のコマンドを使います。

| すること | コマンド |
| --- | --- |
| 書き方を調べる | `pnpm lint` |
| 書き方の違反を自動で直す | `pnpm lint --fix` |
| 型を調べる | `pnpm typecheck` |
| テストする | `pnpm test` |

### アプリの起動と確認

次のコマンドを実行し、ブラウザで <http://localhost:3000> を開きます。

```
pnpm install
pnpm dev
```

止めるときは、実行したターミナルで `Ctrl+C` を押します。
