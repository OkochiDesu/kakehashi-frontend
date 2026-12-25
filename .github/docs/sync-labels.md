# ラベルの同期（sync-labels.yml）

GitHub のラベルを、[.github/labels.yml](../labels.yml) の一覧に合わせます（[ADR infra-0010](../../docs/adr/infra-0010-labels-as-code.md)）。ラベルの名前はワークフローとスクリプトが使うので、ラベルもコードと同じ PR で変え、マージした時点でそろうようにします。

| きっかけ | 動くジョブ | すること |
| --- | --- | --- |
| `.github/labels.yml` かこのワークフローを変える PR | `dry-run` | 作る、直す、名前を変える、消すラベルを、実行ログに出す。ラベルは変えない |
| その `main` への push、`main` での手動の実行 | `sync` | 一覧のとおりに、ラベルを作る、直す、名前を変える。一覧にないラベルは消す |

| 決めたこと | 理由 |
| --- | --- |
| 一覧にないラベルは消す | 一覧が、GitHub のラベルのすべてを表すようにするため |
| 名前を変えるときは、前の名前を `from_name` に書く | 作り直さずに名前を変え、付いている Issue と PR からラベルが外れないようにするため |

- GitHub の画面で作ったラベルも消えるので、ラベルは一覧に足します。Dependabot が付けるラベル（dependencies、github_actions）も、一覧に書いています。
- `from_name` は、名前を変えた後、次の PR で消します。
- コードの中の名前は、CI の [test-sync-labels.sh](../scripts/sync-labels/tests/test-sync-labels.sh) が一覧と比べます。Issue の状態の並びが `set-status.sh` と同じかも調べます。
- Action は [crazy-max/ghaction-github-labeler](https://github.com/crazy-max/ghaction-github-labeler) を使います。一覧は Action が GitHub の API で読むので、リポジトリは取得しません。
