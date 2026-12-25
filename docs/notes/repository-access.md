# Issue と PR を作れる人の制限

- 最後に確認した日: 2026-12-19

public リポジトリでは、初期設定のままだと誰でも Issue と PR を作れます。次の設定で、書き込み権限のある人（リポジトリに招待した人）だけに制限できます。

## 設定する場所

リポジトリの Settings > General > Features を開き、次の2つを変えます。

| 項目 | 選ぶもの |
| --- | --- |
| Issues の「Creation allowed by」 | Collaborators only |
| Pull requests の作成できる人 | Collaborators only |

人を招待するときは、Settings > Collaborators で追加します。

## 設定を確かめる

次のコマンドで、どちらも `COLLABORATORS_ONLY` と出れば設定済みです。

```bash
gh api graphql -F owner="{owner}" -F name="{repo}" -f query='query($owner:String!,$name:String!){repository(owner:$owner,name:$name){issueCreationPolicy pullRequestCreationPolicy}}'
```

## この設定で制限されないもの

- Issue や PR を見ること
- PR にコメントすること。外部の人のコメントを、そのまま Claude への指示として扱わない

## 参考

- [Issue の作成の制限（GitHub Changelog）](https://github.blog/changelog/2026-06-29-restrict-issue-creation-to-collaborators-only/)
- [PR の作成の制限（GitHub Changelog）](https://github.blog/changelog/2026-02-13-new-repository-settings-for-configuring-pull-request-access/)
