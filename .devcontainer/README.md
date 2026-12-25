# .devcontainer/

人間が VS Code で開発するための環境定義。個人の設定は含めず、全員・将来の CI でも共通して使える最小構成にしています。

| ファイル | 役割 |
| --- | --- |
| [Dockerfile](Dockerfile) | コンテナのベースイメージ。Node.js と pnpm の本体は入れず、バージョン管理ツール `mise` だけを用意する |
| [devcontainer.json](devcontainer.json) | VS Code の devcontainer 設定（feature・環境変数・ボリューム・拡張機能） |
| [post-create.sh](post-create.sh) | コンテナ作成後に1回だけ走る初期化スクリプト |

開発ツールのバージョン自体は `.devcontainer/` の外、リポジトリ直下の [mise.toml](../mise.toml) に1か所だけ定義されています。ここを変えれば devcontainer と GitHub Actions の両方に反映されます。

## できあがるまでの流れ

```mermaid
flowchart TB
    subgraph image["① イメージビルド（Dockerfile）"]
        A1["ubuntu-24.04 ベース"] --> A2["jq, unzip を apt install"]
        A2 --> A3["mise 本体をインストール\n（curl https://mise.run）"]
    end

    subgraph create["② コンテナ作成（devcontainer.json）"]
        B1["feature を追加\ngithub-cli"] --> B2["ボリュームをmount\n.claude, gh, mise, pnpm"]
        B2 --> B3["postCreateCommand を実行"]
    end

    subgraph init["③ 初期化（post-create.sh）"]
        C1["ボリュームの所有者を\nvscodeユーザーに揃える"] --> C2["git safe.directory を登録\n（Windowsマウント対策）"]
        C2 --> C2b["git フックを有効化\n（mainへの直接pushを止める）"]
        C2b --> C3["CRLFのシェルスクリプトが\nないか警告チェック"]
        C3 --> C4["mise install で\nmise.toml通りのツールを導入"]
        C4 --> C5["Claude Code CLIを\nインストール"]
        C5 --> C6["入ったツールの\nバージョンを表示"]
    end

    image --> create --> init
```

## 補足

- `.claude` / `gh` の設定（`~/.config/gh`）/ `mise` のダウンロードキャッシュ / pnpm が保存したライブラリは名前付きボリュームに保存されるため、コンテナを作り直してもログイン状態やキャッシュは消えません。
- `gh` は初回だけ `gh auth login` でログインします。認証情報はボリュームに平文で保存されることがあるため、ボリュームを他の人と共有しないでください。
- Windows からマウントした場合に git が「dubious ownership」で止まる問題を [post-create.sh](post-create.sh) 内で回避しています。
- 同じ `Dockerfile` ベースの構成が壊れていないかは、`.github/workflows/toolchain-check.yml` が PR ごとに確認します（詳細: [../.github/workflows/README.md](../.github/workflows/README.md)）。
