# .github/actions/setup-toolchain/

GitHub Actions の実行環境に、[../../../mise.toml](../../../mise.toml) に書かれた版の開発ツールを入れ、`main` で保存したライブラリを取り出す composite action。[.devcontainer/post-create.sh](../../../.devcontainer/post-create.sh) が手元の環境でやっていることと、同じ定義（`mise.toml`）を使ってCI側でも揃えます。

```mermaid
flowchart LR
    M["mise.toml\n(node、pnpm)"] --> A["jdx/mise-action@v5\nでmiseを実行"]
    A --> B["mise run versionsで版を表示\n(ログ確認用)"]
    B --> C["ライブラリを\nキャッシュから取り出す"]
```

これを呼び出すのは、次の6つのジョブです（各ワークフローの説明は [workflows/README.md](../../workflows/README.md)）。

| ワークフロー | ジョブ | 使う目的 | `cache` |
| --- | --- | --- | --- |
| `toolchain-check.yml` | `actions-toolchain` | `mise.toml` の開発ツールが入ることを確かめる | `"true"`（既定） |
| `ci.yml` | `check` | `mise run build` でビルドとテストを行う | `"true"`（既定） |
| `dependency-cache.yml` | `save` | ライブラリを保存する前に、今のキャッシュを確かめる | `"true"`（既定） |
| `ai-implement.yml` | `implement` | Claude が `mise run build` で変更を確かめる | `"false"` |
| `ai-fix.yml` | `fix` | Claude が `mise run build` で変更を確かめる | `"false"` |
| `ai-resolve-conflict.yml` | `resolve` | Claude が `mise run build` で、競合を解消した結果を確かめる | `"false"` |

入力 `cache` は、入れた開発ツールをキャッシュに保存し、次から使うかを決めます。既定は `"true"` です。Claude が動くジョブでは `"false"` にします。Claude は開発ツールのファイルを書き換えられるので、保存すると、書き換えたものをほかのワークフローが使うおそれがあるためです。

ライブラリ（今は pnpm が保存したもの）は、`cache` の値にかかわらず、キャッシュから取り出すだけです。保存は、Claude が動かず `main` だけで動く [dependency-cache.yml](../../workflows/dependency-cache.yml) が行います。

- ライブラリの設定（今は `pnpm-lock.yaml`）を変えた PR では、近いキャッシュを使い、足りない分だけをダウンロードします。
- キャッシュがないときは、今までどおりすべてダウンロードします。

アプリの言語を変えるときは、`action.yml` の「ライブラリの置き場所と、キャッシュの名前を決める」のステップだけを変えます。
