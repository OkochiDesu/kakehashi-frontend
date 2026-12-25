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
├── .github/         CI/CD と、Issue → AI 実装の自動化ワークフロー。その説明の文書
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
    E -- いいえ --> F["元の Issue にコメントして終了\n（続きを別の Issue に引き継いだら、\n元の Issue は自動で閉じる）"]
    E -- はい --> H["スクリプトがコミットして push し、\nPR を作成"]
    H --> CI["CI が検査し、成功したら\n別の Claude がレビューして\n指摘をコメントする"]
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
    R --> T{"「進め方」に、手元の\nClaude Code に頼むよう\n書かれている?"}
    T -- いいえ --> S
    T -- はい --> U["人間: ラベルを付けずに、\n手元の Claude Code に頼む"]
```

### 人間が行うこと

| 場面 | 行うこと |
| --- | --- |
| 作業を頼む | Issue を登録し、内容が決まったら「Issue_Workflows実行依頼」ラベルを付ける |
| PR に「PR_確認待ち」ラベルが付いた | `PR_影響大` のものほどよく確認し、承認してマージする（[このラベルの PR の一覧](../../pulls?q=is%3Apr+is%3Aopen+label%3APR_%E7%A2%BA%E8%AA%8D%E5%BE%85%E3%81%A1)） |
| 自動マージがオフか、取り消しで止まっている | 「PR_確認不要」ラベルの PR も、確認してマージする（[このラベルの PR の一覧](../../pulls?q=is%3Apr+is%3Aopen+label%3APR_%E7%A2%BA%E8%AA%8D%E4%B8%8D%E8%A6%81)） |
| PR を確認する | 直してほしいときは、PR の「Files changed」で行にコメントする。自動で直り、返信が付く |
| 「確認させてください」と返信が来た | 同じ場所に答えを返信する |
| PR に「PR_AI対応不可」ラベルが付いた | PR のコメントで理由を確かめ、やり直すか、手元の Claude Code に直すよう頼む |
| PR に「PR_競合あり」ラベルが付いた | PR のコメントで理由を確かめ、手元で `main` を取り込んで解消するか、手元の Claude Code に頼む |
| 自分の指摘が直った | 確かめて「Resolve conversation」を押す |
| 確認用の Issue（「要確認:」）ができた | 対応するなら、回答欄にチェックを付けて「Issue_Workflows実行依頼」ラベルを付ける（「進め方」に手元の Claude Code に頼むよう書かれていれば、ラベルを付けずに頼む）。対応しないなら閉じる |

ラベルが付く場面と、付かないときにすることは [Issue と PR の状態](.github/status.md) にあります。

#### AI が自動で答える範囲

- Claude への制限を決めるファイル（`.github/workflows/`、`.claude/settings.json` など。[一覧と理由](docs/adr/infra-0020-ai-config-changes.md)）を変える PR の指摘は、自動では直しません。ほかの設定を変える PR では、自動で直します。
- 直さない PR には、理由を PR のコメントで知らせます。AI レビューの指摘が残っている間は、ラベル「PR_AI対応不可」も付くので、手元の Claude Code に頼みます。
- PR の会話欄に持ち主が書いたコメントにも、自動で答えます。質問や連絡（お礼など）にも返信が付き、そのたびに Claude の利用枠を使います。

文書の変更など影響の小さい PR は、AI レビューの指摘がなければ、人間の承認なしでマージします。リポジトリの変数 `AUTO_MERGE` が `on` のときだけ動きます（[対象と、取り消し方](.github/docs/auto-merge.md)）。

### Claude の権限と、従うルール

- Claude Code を動かすジョブには読み取り専用のトークンだけを渡し、`git commit` / `git push` / `gh` コマンドの実行も禁止しています。コミット・push・PR 作成・Issue 操作は、すべて別ジョブのスクリプトが行います（詳細: [自動実装の説明](.github/docs/ai-implement.md)）。
- PR を出す前に、変更を作った経緯を知らない別の Claude が変更を確かめます（最大2往復）。結果は PR の「別の Claude によるレビュー」に書かれます。PR を作った後の AI レビューとは別に行います。
- PR は、自動実装が作った最初の版も含めて、CI が成功した後に Claude がレビューし、`kakehashi-reviewer[bot]` の名前で指摘を書きます。1つの PR で2回までで、承認はしません（詳細: [AI レビューの説明](.github/docs/ai-review.md)）。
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
| 毎日の改善（ラベル「Issue_毎日の改善」） | スクリプト。Claude が毎日1つ選んだ、文書か足りないテストの改善（[仕組み](.github/docs/daily-improve.md)） | Issue_確認待ち。すぐに実装が始まる |

### Issue と PR の状態

ラベルで表します。意味、移り変わり、次に行うことは [.github/status.md](.github/status.md) にあります。

### 本文とコメントの使い分け

Claude に渡るのは、Issue のタイトルと本文だけです。

- **本文**: 決定した内容を書きます。Claude への指示になります。
- **コメント**: 人間同士の議論や、経緯の記録に使います。決まったことは本文に書き写します。

### 確認用の Issue（「要確認:」）に答えて、実装を始める

1. Issue を開き、「判断してほしいこと」を読む
2. 「回答欄」の選択肢にチェックを付ける（押すだけで保存される）。条件を足すときは、本文を編集して「補足:」の後に書く
3. 本文の最後の「進め方」を見て、「Issue_Workflows実行依頼」ラベルを付ける。手元の Claude Code に頼むよう書かれていれば、ラベルを付けずに、Issue の番号を伝えて頼む
4. できた PR を確認する

- 対応しない場合は、ラベルを付けずに Issue を閉じます。
- 手元の Claude Code に頼むのは、Claude への制限を決めるファイルを直す Issue です。ラベルを付けても、自動実装では直せません（[一覧と理由](docs/adr/infra-0020-ai-config-changes.md)）。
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
