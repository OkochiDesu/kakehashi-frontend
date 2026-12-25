# セキュリティポリシー

## 脆弱性の報告

脆弱性を見つけたときは、公開の Issue や Pull Request に書かないでください。直る前に攻撃の方法が知られてしまうためです。

次の手順で、非公開で報告してください。

1. [Security タブ](https://github.com/OkochiDesu/kakehashi-frontend/security)を開く。
2. 「Report a vulnerability」を押す。
3. フォームに、脆弱性の内容と再現の手順を書いて送る。

[非公開の報告のフォームを直接開く](https://github.com/OkochiDesu/kakehashi-frontend/security/advisories/new)

報告の流れは次のとおりです。

```mermaid
flowchart TD
    A["脆弱性を見つける"] --> B{"main の最新のコードにあるか"}
    B -- ない --> X["対象外（下の「対象」を参照）"]
    B -- ある --> C["Security タブから非公開で報告する"]
    C --> D["リポジトリの持ち主が内容を確認する"]
    D --> E["持ち主が、公開されない場所で修正を作る"]
    E --> F["修正を main に取り込む"]
```

非公開の報告から作る修正は、自動実装（Issue から PR を作る仕組み）には載せません。自動実装の Issue、PR、実行ログは公開されるので、直す前に攻撃の方法が知られてしまうためです。

## 自動で見つける脆弱性の対応

依存ライブラリとコードの脆弱性は、GitHub が自動で調べます。見つかった後は、次の流れで直します。

```mermaid
flowchart TD
    A["依存ライブラリの脆弱性"] --> B["Dependabot alerts が知らせる"]
    B --> C["Dependabot security updates が、更新の PR を作る"]
    D["コードの脆弱性"] --> E["CodeQL がアラートを出す"]
    E --> F["codeql-issues.yml が、アラートごとに Issue を作る（毎日）"]
    F --> F2["持ち主が Issue を確かめ、「Issue_Workflows実行依頼」ラベルを付ける"]
    F2 --> G["自動実装が PR を作る"]
    C --> H["人間がレビューしてマージする"]
    G --> H
```

CodeQL のアラートから作る Issue は公開されます。脆弱性の場所と種類が、直す前に公開されることになります。理由は [infra-0018](docs/adr/infra-0018-codeql-alert-issues.md) にあります。

## 対象

対象は、`main` ブランチの最新のコードだけです。それ以外のブランチと、過去のコミットは対象にしません。
