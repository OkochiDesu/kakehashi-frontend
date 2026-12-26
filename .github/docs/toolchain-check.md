# 開発環境の検査（toolchain-check.yml）

開発環境の定義（開発ツールの版や devcontainer）を変える PR で、GitHub Actions と手元の両方の環境が動くかを確かめます。壊れた定義が `main` に入る前に見つけるためです。

```mermaid
flowchart LR
    PR["mise.toml / .devcontainer/**\nsetup-toolchain / toolchain-check.yml\nを変更するPR"] --> J1["actions-toolchainジョブ\nsetup-toolchain action が動くか確認"]
    PR --> J2["devcontainer-buildジョブ\nDockerfileから実際にビルドし\nmise run versionsを確認"]
```
