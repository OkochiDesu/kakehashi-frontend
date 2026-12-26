# CI（検査）（ci.yml）

すべての PR で、次の5つを調べます。途中で失敗しても残りを続けるので、1回で問題がすべて分かります。

| 検査 | 使うもの |
| --- | --- |
| ワークフローの書き方 | [actionlint](https://github.com/rhysd/actionlint)。対応していない書き方は [actionlint.yaml](../actionlint.yaml) で対象から外す |
| シェルスクリプトの書き方 | [shellcheck](https://www.shellcheck.net/) |
| スクリプトの試験 | [scripts/](../scripts/README.md) の各フォルダと `.claude/hooks/` の `tests/test-*.sh` |
| 文書のリンク切れと、`docs/` と `.github/docs/` の目次への載せ忘れ | [check-docs.sh](../scripts/ci/check-docs.sh) |
| アプリのビルドとテスト | `mise run build`。中身のコマンドと開発ツールの版は `mise.toml` に書く（[setup-toolchain](../actions/setup-toolchain/README.md)） |

PR の中のファイルを実行するので、シークレットと書き込みの権限は渡しません。自動実装と自動修正の Claude も、同じ開発ツールで `mise run build` を実行し、成功を確かめてから終えます。
