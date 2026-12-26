# docs/

開発のルール、設計判断の記録、技術的な備忘録の置き場です。コード本体のドキュメントではありません。

読む文書は、作業の内容から選びます。個々の文書の一覧は、それぞれのフォルダの README.md にあります。

- [rules/](rules/README.md) — 開発のルール（コミットメッセージなど）。**作業を始める前に**、一覧を見て当てはまるものを読む
- [adr/](adr/README.md) — 「何を、なぜ決めたか」の記録（ADR）。構成、CI、テスト環境などを変えるときや、今の方針の理由を知りたいとき、新しく方針を決めたときに読む
- [notes/](notes/README.md) — 仕組みの説明、設定の手順、つまずいた点（備忘録）。GitHub App、リポジトリの権限、セキュリティの設定、別のリポジトリへの展開、GitHub Actions を扱うときや、設定の手順を知りたいときに読む
- [map/](map/README.md) — GitHub、CI、ワークフロー、Claude Code、アプリの関係を1枚で見られる地図（[公開先](https://okochidesu.github.io/kakehashi-frontend/)）。初めて参加したときや、変更がどこに影響するかを調べるときに見る
- [TODO.md](TODO.md) — 動作未検証の項目、将来検討する拡張などのチェックリスト。次に何をするかを決めるときや、今は未対応の事柄かを確かめるときに読む

ワークフロー（自動実装、AI レビュー、自動修正、自動マージなど）の流れと設計の理由は、[.github/docs/](../.github/docs/README.md) にあります。ワークフローを調べる・変えるときに読みます。

## 文書の置き場所

| 何の説明か | 置く場所 |
| --- | --- |
| 1つのフォルダの中だけ | そのフォルダ（例: `.github/docs/`、`.github/status.md`、`.devcontainer/README.md`） |
| 複数のフォルダか、GitHub の画面の設定にまたがる | `docs/` |
| 開発のルールと、設計判断の記録（ADR） | `docs/rules/`、`docs/adr/`。1つのフォルダだけに関わるものも、ここに置く |

- `.github/workflows/` には、一覧の `README.md` のほかに文書を置きません。GitHub Actions の Claude が変えられない場所なので、文書の直しも人間の作業になるためです。
- この置き方にした理由は [infra-0031](adr/infra-0031-document-locations.md) にあります。
