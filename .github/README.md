# .github/

CI/CD と、「Issue に『Issue_Workflows実行依頼』ラベルを付けると Claude Code が実装して PR を作る」自動化の定義一式。

```
.github/
├── workflows/                 GitHub Actions のワークフロー本体（一覧は workflows/README.md）
├── actionlint.yaml            ワークフローの検査で、対象から外すもの
├── labels.yml                 リポジトリのラベルの一覧（sync-labels.yml が GitHub に合わせる）
├── docs/                      ワークフローの説明（流れ、図、設計の理由、使い方）
├── status.md                  Issue と PR の状態（ラベルの意味、移り変わり、次に行うこと）
├── dependabot.yml             外部の Action と npm のライブラリの更新を月1回調べる設定
├── followup-issue.md          自動実装が後で対応すべきことを Issue にするときの形式
├── pull_request_template.md   PR の本文のひな形
├── actions/setup-toolchain/   ワークフローが共有する「開発ツールを入れ、ライブラリを取り出す」処理（composite action）
├── scripts/                   ワークフローが呼び出すシェルスクリプト（ワークフローごとにフォルダを分ける）
└── ISSUE_TEMPLATE/ai-task.yml  AI に作業を頼むときのIssueフォーム
```

詳しくはサブフォルダの README を参照してください。

- [docs/README.md](docs/README.md) — ワークフローの説明
- [status.md](status.md) — Issue と PR の状態
- [workflows/README.md](workflows/README.md) — ワークフローの一覧と、起動できる人
- [actions/setup-toolchain/README.md](actions/setup-toolchain/README.md)
- [scripts/README.md](scripts/README.md)
- [ISSUE_TEMPLATE/README.md](ISSUE_TEMPLATE/README.md)

## このフォルダ内のファイルの関係

```mermaid
flowchart LR
    T["ISSUE_TEMPLATE/ai-task.yml\n（Issue作成フォーム）"] --> I["Issue"]
    I --> W1["workflows/ai-implement.yml"]
    W1 -->|使う| A["actions/setup-toolchain\n（mise.toml の開発ツールを入れる）"]
    W2["workflows/toolchain-check.yml"] --> A
    W3["workflows/ci.yml"] --> A
    W4["workflows/ai-fix.yml"] --> A
    W5["workflows/ai-resolve-conflict.yml"] --> A
    W6["workflows/dependency-cache.yml"] --> A
```
