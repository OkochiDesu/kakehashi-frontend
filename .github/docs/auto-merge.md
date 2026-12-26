# 影響の小さい PR の自動マージ（pr-ready.yml）

影響レベル小の PR を、人間の承認なしでマージする仕組みです。[pr-ready.yml](../workflows/pr-ready.yml) の `merge` ジョブが行います。リポジトリの変数 `AUTO_MERGE` が `on` のときだけ動きます。

```mermaid
flowchart TD
    A["PR_確認不要 が付いた"] --> B{"AUTO_MERGE が on？"}
    B -->|いいえ| H(["人間がマージする"])
    B -->|はい| C{"自動でマージした PR が\n取り消されている？"}
    C -->|はい| H
    C -->|いいえ| D{"条件を調べ直して、\nすべて満たす？"}
    D -->|いいえ| H
    D -->|はい| E["マージ専用の App がマージし、\nPR_自動マージ と、取り消し方の\nコメントを付ける"]
```

## マージする条件

`PR_確認不要` が付く条件（[判定の説明](pr-impact.md)）に、次の2つを加えます。ラベルが付いた後の変化を見落とさないように、マージの直前にすべて調べ直します。

- 今の版で、CI（`check`）と、人間の作業の検査（`human-tasks`）が成功している
- 調べた後に push されていない

## 人間がすること

| 場面 | すること |
| --- | --- |
| マージの前に自分で確かめたい PR がある | PR にコメントする。自動ではマージしなくなる |
| 自動でマージされた PR を見たい | ラベル `PR_自動マージ` で絞る。人間がマージした PR は `PR_人間マージ` |
| 間違いを見つけた | その PR の「Revert」を押し、できた PR をマージする。取り消しの PR を作った時点で、自動マージは全体が止まる |
| 取り消しの後に再開する | 取り消した PR から、ラベル `PR_自動マージ` を外す |
| すぐに止めたい | `gh variable delete AUTO_MERGE` を実行する。動いている実行があれば、Actions の画面で止める |
| 解決していない会話か、「マージ前に人間がすること」が残っている | `PR_確認待ち` が付く。会話を解決するか、チェックを付けると、次に `pr-ready.yml` が動いたときに `PR_確認不要` に変わり、マージする |

取り消しは、「Revert」で作った PR か、`main` に入った `git revert` のコミットで見つけます。別の PR で内容を直しただけでは、止まりません。

## 準備

リポジトリの持ち主が、1回だけ行います。

### 1. マージ専用の GitHub App を作る

[App の作成画面](https://github.com/settings/apps/new)で、`kakehashi-merger` を作ります。手順は [Claude 用の App](../../docs/notes/github-app.md#作り方) と同じで、権限だけが違います。

| 項目 | 設定 |
| --- | --- |
| Webhook の「Active」 | オフ |
| Contents | Read and write |
| そのほかの権限 | No access |
| インストールする場所 | `kakehashi-frontend` だけ |

### 2. Environment `auto-merge` を作る

Settings > Environments で作り、「Deployment branches and tags」は `main` だけにします。

| 種類 | 名前 | 値 |
| --- | --- | --- |
| Environment secrets | `KAKEHASHI_MERGER_PRIVATE_KEY` | App の `.pem` の中身すべて |
| Environment variables | `KAKEHASHI_MERGER_CLIENT_ID` | App の「General」にある Client ID |

登録したら、ダウンロードした `.pem` は消します。手元には置きません。

### 3. `main` の保護を2つに分ける

Settings > Rules > Rulesets で行います。承認が要らない時間を作らないように、新しいほうを先に作ります。

1. 「New branch ruleset」で「人間の承認」を作る

   | 項目 | 設定 |
   | --- | --- |
   | Enforcement status | Active |
   | Bypass list | 「Repository admin」と「kakehashi-merger」。どちらも「For pull requests only」にする |
   | Target branches | Include default branch |
   | Rules | 「Require a pull request before merging」だけを選び、Required approvals を1にする |

2. 今ある「main の保護」の Required approvals を、1から0に変える。ほかの設定と Bypass list は変えない

`kakehashi-merger` は「main の保護」の Bypass list に入れません。入れると、CI の成功と会話の解決を飛ばしてマージできてしまいます。

### 4. 始める

```bash
gh variable set AUTO_MERGE --body on
```

## 設計の理由

| 決めたこと | 理由 |
| --- | --- |
| ラベルを付けた後に、別のジョブでマージする | マージ専用の App の鍵を、マージする PR があるときだけ使うため |
| ラベルが付いていても、条件を調べ直す | ラベルが付いた後に、人間のコメントや push があるため。ラベルは手でも付けられる |
| `PR_自動マージ` を、マージの前に付ける | 取り消しを見つける目印のため。後に付けると、途中で止まったときに目印のない PR が残る |
| 元の Issue は、別のジョブが標準のトークンで閉じる | マージ専用の App は Issue の権限を持たず、GitHub が自動では閉じないため。閉じないと、毎日の改善が次の日から始まらない |
| Issue を閉じるジョブは、マージする PR がなくても動かす | 閉じる前に実行が止まったり失敗したりしても、次の実行で閉じるため。人間が開き直した Issue は閉じない |
| 止まったことを、別の場所に記録しない | 取り消しの記録とラベルから毎回調べれば、記録とのずれが起きないため |
| 止まっているときも、実行は失敗にしない | 止めた人間は知っているため。失敗にすると、PR が動くたびに失敗が増える |

方法を選んだ理由は [infra-0026](../../docs/adr/infra-0026-auto-merge.md) にあります。
