# 脆弱性の検査と通知の設定

- 最後に確認した日: 2026-12-21

使っているライブラリの脆弱性の通知、コードの脆弱性の検査、外部からの非公開の報告の窓口を、GitHub の設定の画面で有効にしています。どれも画面だけの設定で、リポジトリのファイルには残りません。設定が戻っていないかは、下の「設定を確かめる」のコマンドで調べます。

## 有効にしているもの

Settings > Advanced Security（古い画面では Code security）で設定します。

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

Settings > General > Features で設定します。

| 画面の項目 | 無効にした理由 |
| --- | --- |
| Wikis | 文書はすべて `docs/` に置く。Wiki を残すと、リポジトリの外に情報が分かれる |
| Projects | 作業は Issue とラベルで管理していて、使っていない |

## 設定を確かめる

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

