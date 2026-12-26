# Claude 用の GitHub App

- 最後に確認した日: 2026-12-20

`kakehashi-ai` は、Claude が GitHub に投稿するときの身分として使う GitHub App です。App の権限で投稿すると、人間のアカウントではなく `kakehashi-ai[bot]` と表示されます。

自動実装（`.github/workflows/ai-implement.yml`）、指摘への自動の対応（`ai-fix.yml`）、main との競合の解消（`ai-resolve-conflict.yml`）、手元の Claude Code の投稿で使います。PR のレビューと、影響の小さい PR のマージには、別の App を使います（[レビュー用の App](#レビュー用の-app)、[マージ専用の App](../../.github/docs/auto-merge.md#準備)）。

## 仕組み

1. App の秘密鍵で、App 本人であることを証明する
2. GitHub から、1時間だけ使えるトークンを受け取る
3. そのトークンで push、PR の作成、コメントを行う

秘密鍵に期限はなく、持っている人は App になりすませます。トークンより厳重に扱います。

## 作り方

1. [App の作成画面](https://github.com/settings/apps/new)で次のとおり入力し、「Create GitHub App」を押す

   | 項目 | 設定 |
   | --- | --- |
   | Webhook の「Active」 | オフ |
   | Contents、Issues、Pull requests | Read and write |
   | Actions | Read-only |
   | そのほかの権限 | No access |
   | インストールできる場所 | Only on this account |

2. 左のメニューの「Credentials」>「Key pairs」>「New key」で、秘密鍵（`.pem`）をダウンロードする
3. 左のメニューの「Install App」で、「Only select repositories」を選び、`kakehashi-frontend` だけにインストールする

秘密鍵は、リポジトリのフォルダに置かず、チャットや Issue にも貼りません。

## 秘密鍵の置き場所

| 使う場所 | 置き場所 |
| --- | --- |
| 自動実装、指摘への自動の対応、main との競合の解消 | Environment `ai-publish` のシークレット `KAKEHASHI_AI_PRIVATE_KEY` |
| 手元の Claude Code | devcontainer の `~/.config/gh/kakehashi-ai.pem`。このフォルダは、コンテナを作り直しても残る |

手元に置くときは、Windows の PowerShell で次を実行します。ファイルの場所は、実際のものに変えてください。

```powershell
docker cp "$HOME\Downloads\kakehashi-ai.2026-12-18.private-key.pem" kakehashi-frontend_devcontainer:/home/vscode/.config/gh/kakehashi-ai.pem
```

続けて、devcontainer のターミナルで、自分だけが読めるようにします。

```bash
sudo chown vscode:vscode ~/.config/gh/kakehashi-ai.pem && chmod 600 ~/.config/gh/kakehashi-ai.pem
```

両方に置いたら、ダウンロードしたファイルは消します。なくしても、新しい鍵を作れば使えます。

## 手元での使い方

Claude Code が次の仕組みで使います。人間が自分で実行する `gh` と `git` には影響しません。

| 操作 | bot の名前にする仕組み |
| --- | --- |
| commit | `.claude/settings.json` の `env` で、作成者を設定している |
| PR や Issue の作成、コメント | `gh` を使おうとすると hook（`.claude/hooks/require-gh-ai.sh`）が止め、`gh-ai.sh` を使うよう Claude に伝える |
| push、`gh api` での返信 | `CLAUDE.md` のルールで `gh-ai.sh` を使う |

```bash
bash .claude/scripts/gh-ai.sh pr comment 5 --body "コメント"   # 引数は gh と同じ
bash .claude/scripts/gh-ai.sh git push -u origin <ブランチ>    # git も使える
```

## レビュー用の App

`kakehashi-reviewer` は、AI レビュー（`.github/workflows/ai-review.yml`）の指摘を書く GitHub App です。作り方は `kakehashi-ai` と同じで、次の点だけが違います。

| 項目 | 設定 |
| --- | --- |
| Contents | Read-only |
| Pull requests | Read and write |
| そのほかの権限 | No access |
| 秘密鍵の置き場所 | Environment `ai-review` のシークレット `KAKEHASHI_REVIEWER_PRIVATE_KEY` だけ。手元には置かない |

## 招待した人が使うとき

秘密鍵は、App の持ち主（このリポジトリの持ち主と同じ人）だけが発行できます。

1. 持ち主が、先に CODEOWNERS と `main` の保護で、自分の承認を必須にする
2. 持ち主が、「Credentials」>「Key pairs」>「New key」で、その人専用の鍵を作る。1つの App に25個まで作れる
3. 持ち主が、どの鍵を誰に渡したかを控え、パスワード管理アプリの共有機能などで渡す。メールやチャットでは送らない
4. 受け取った人が、上の「秘密鍵の置き場所」のとおりに、自分の devcontainer に置く
5. その人が抜けるときは、持ち主がその人の鍵だけを消す

## つまずいた点

- **秘密鍵を作る場所が見つからない**: 「General」の画面にはない。古い説明には「Private keys」の「Generate a private key」と書かれているが、今は「Credentials」の中にある。
- **`docker cp` で「no such file or directory」と出る**: VS Code のターミナルはコンテナの中なので、Windows のファイルが見えない。Windows 側の PowerShell で実行する。
- **App の権限では `.github/workflows/` を変更できない**: 「Workflows」の権限を付けていないため。AI だけでワークフローを変えられないように、意図して外している。

## 参考

- [秘密鍵の管理（GitHub Docs）](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/managing-private-keys-for-github-apps)
- [自分の App のインストール（GitHub Docs）](https://docs.github.com/en/apps/using-github-apps/installing-your-own-github-app)
