# 脆弱性の検査と通知の設定

- 最後に確認した日: 2026-12-21

使っているライブラリの脆弱性の通知、コードの脆弱性の検査、外部からの非公開の報告の窓口を、GitHub の設定で有効にしています。設定の値を決めている場所は、設定によって違います。

| 値を決めている場所 | 設定 |
| --- | --- |
| [setup-repository.sh](../../.github/scripts/setup-repository/setup-repository.sh) | Dependabot alerts、Dependabot security updates、CodeQL、Private vulnerability reporting、Secret scanning と Push protection、Wikis、Projects |
| 画面だけ（スクリプトは扱わない） | Dependency graph、Validity checks、Non-provider patterns |

設定が変わっていないかは、「[設定を確かめる](#設定を確かめる)」の方法で調べます。

## 設定を変える

スクリプトが値を決めている設定は、次の順に変えます。

1. `setup-repository.sh` の、決めた値と、直すときに GitHub へ送る内容の両方を直し、PR で確認する
2. マージした後に、リポジトリの管理者が、スクリプトを `--apply` を付けて実行する（[実行の仕方](new-repository.md#3-スクリプトで設定を作る)）

Dependabot alerts、Dependabot security updates、Private vulnerability reporting を無効にするときは、`sync` の行の決めた値を `true` から `false` に変え、同じ行の `send PUT` を `send DELETE` に変えます。`send PUT` は決めた値に関係なく設定を有効にするので、値だけを変えると、有効のまま「直した」と表示されます。

Dependabot alerts を無効にするときは、`sync` の行の上にある `alerts=なし` も `alerts=false` に変えます。変えないと、無効になった後も「違う」と表示され続けます。

画面だけで変えると、次に誰かが `--apply` を付けて実行したときに、スクリプトで決めた元の値に戻ります。

画面だけの設定は、GitHub の画面で変えます。

## 有効にしているもの

画面では、Settings > Advanced Security（古い画面では Code security）で見られます。

| 画面の項目 | すること |
| --- | --- |
| Dependency graph | `pnpm-lock.yaml` などから、使っているライブラリの一覧を作る。下の2つは、この一覧をもとに動く |
| Dependabot alerts | 使っているライブラリに脆弱性が公表されると、Security タブに警告を出して通知する |
| Dependabot security updates | 警告が出たライブラリを、脆弱性を直した版へ上げる PR を作る。月1回の定期の更新（`.github/dependabot.yml`）とは別に、警告が出たときに作る |
| Code scanning の CodeQL analysis（Default） | コード（JavaScript と TypeScript）とワークフロー（GitHub Actions）を解析し、脆弱性のパターンを探す。PR と `main` への push のたびに、GitHub が実行する。ワークフローのファイルはない |
| Private vulnerability reporting | 外部の人が、脆弱性を公開の Issue ではなく、非公開で報告できるフォームを Security タブに出す |
| Secret scanning と Push protection | トークンなどの秘密の文字列を見つけ、push の時点で止める |

Secret scanning の「Validity checks」と「Non-provider patterns」は無効のままです。任意の設定で、なくても上の検査は動きます。

CodeQL の結果は、`main` の保護（ruleset「main の保護」）の必須の検査には加えていません。

## 無効にしているもの

画面では、Settings > General > Features で見られます。

| 画面の項目 | 無効にした理由 |
| --- | --- |
| Wikis | 文書はすべて `docs/` に置く。Wiki を残すと、リポジトリの外に情報が分かれる |
| Projects | 作業は Issue とラベルで管理していて、使っていない |

## 設定を確かめる

スクリプトが値を決めている設定は、`setup-repository.sh` を `--apply` なしで実行すると、決めた値との違いをまとめて調べられます。設定は変わりません。実行の仕方は、「[3. スクリプトで設定を作る](new-repository.md#3-スクリプトで設定を作る)」にあります。

1つずつ調べるときは、次のコマンドを使います。

```bash
R=repos/OkochiDesu/kakehashi-frontend

# Dependabot alerts: 一覧（空でもよい）が返れば有効。無効なら 403
gh api $R/dependabot/alerts --jq length

# Dependabot security updates と Secret scanning: enabled ならよい
gh api $R --jq '.security_and_analysis'

# CodeQL: configured と、言語に actions と javascript-typescript が出ればよい
gh api $R/code-scanning/default-setup --jq '"\(.state) \(.languages)"'

# 非公開の報告: {"enabled":true} ならよい
gh api $R/private-vulnerability-reporting

# Wiki と Projects: どちらも false ならよい
gh api $R --jq '{has_wiki, has_projects}'
```

