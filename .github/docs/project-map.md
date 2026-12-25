# 構成の地図の公開（project-map.yml）

構成の地図を、マージのたびに作り直して公開します。決めた理由は [infra-0019](../../docs/adr/infra-0019-project-map-pages.md) にあります。

```mermaid
flowchart LR
    M["main への push"] --> B["build ジョブ\nファイルの中身から地図を作る\n（権限は読み取りだけ）"]
    B -->|地図の HTML だけ| D["deploy ジョブ\nGitHub Pages に公開する"]
```

| 決めたこと | 理由 |
| --- | --- |
| 作るジョブと、公開するジョブを分ける | Pages に書き込む権限を、リポジトリのスクリプトを動かすジョブに渡さないため |
| PR では公開しない | 公開するのは `main` の内容だけのため。PR では `test-project-map.sh` が、地図を作れること、シェルと hook に呼び出し元があること、すべてのワークフローが `docs/map/extra.json` の `routes` のどれかに出ていることを確かめる |

`main` の保護の設定を読めないときは、必須の検査の表示だけを省き、ほかは公開します。
