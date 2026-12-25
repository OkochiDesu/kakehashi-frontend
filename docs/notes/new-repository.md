# 別のリポジトリに同じ構成を作る手順

- 最後に確認した日: 2026-12-25

このリポジトリの自動化（Issue からの実装、AI レビュー、自動マージなど）を、別のリポジトリでも使うときに必要な作業の一覧です。**ファイルのコピーとスクリプトだけでは動きません。** 鍵の登録など、人間が行う作業が残ります。

手順は、このリポジトリの設定とファイルから書き出したものです。別のリポジトリで通して試したことも、スクリプトで実際に設定を書き込んだこともありません（未確認）。

## 全体の順番

| 順番 | 作業 | 行う方法 |
| --- | --- | --- |
| 1 | リポジトリを作り、ファイルをコピーして、固有の値を書き換える | 手作業 |
| 2 | GitHub App を用意する | GitHub の画面 |
| 3 | リポジトリの設定を作る | スクリプト |
| 4 | 鍵と変数を登録する | GitHub の画面か `gh` |
| 5 | 動きを確かめてから、自動マージを始める | Issue と PR |

3 を 4 より先に行うのは、鍵の置き場所（Environment）をスクリプトが作るためです。

始める前に、次を確かめます。

- **public のリポジトリか**: private では、GitHub の契約によって、`main` の保護（ruleset）と Environment が使えません。[料金の一覧](https://docs.github.com/en/get-started/learning-about-github/githubs-plans)で確かめます。
- **Claude の利用枠**: 利用枠は、同じ Claude のアカウントを使うリポジトリで分け合います。

## 1. ファイルをコピーして書き換える

### コピーするもの

| コピーするもの | 内容 |
| --- | --- |
| `.github/`、`.claude/`、`.githooks/`、`CLAUDE.md` | 自動化の本体と、AI へのルール |
| `docs/` | ルール、手順、設計判断。`docs/TODO.md` は作り直す |
| `.devcontainer/`、`mise.toml` | 開発環境 |
| `.gitignore` | AI の作業用ファイルと鍵を、コミットから外す |
| `.gitattributes` | シェルスクリプトの改行を LF にそろえる |

`.gitignore` を別に作るときも、`.ai/`、`*.pem`、`.claude/settings.local.json` の行は必ず残します。`.ai/` がないと、AI が読む Issue の写しなどが PR に入ります。

`main` への最初の push は、`main` の保護ができる前（3 の前）に行います。

### 書き換える値

残っている古い名前は、次のコマンドで探せます。

```bash
git grep -nE 'OkochiDesu|okochidesu|kakehashi|Iv23li' -- ':!docs/adr'
```

| 値 | 主な場所 |
| --- | --- |
| 持ち主とリポジトリの名前、公開先の URL | `.claude/scripts/gh-ai.sh`、`README.md`、`docs/` |
| App `kakehashi-ai` の Client ID | `ai-implement.yml`、`ai-fix.yml`、`ai-resolve-conflict.yml`、`.claude/scripts/gh-ai.sh` |
| App `kakehashi-reviewer` の Client ID | `ai-review.yml` |
| bot の名前 `kakehashi-ai`、`kakehashi-reviewer` | ワークフロー、スクリプト、`.claude/`。App の名前を変えるときだけ |
| commit の作成者の名前とメールアドレス | `.claude/settings.json`。App の名前を変えるときだけ |
| Langfuse の接続先 | `record-metrics.yml` の `LANGFUSE_BASE_URL`。地域が日本のままなら変えない |

`kakehashi-merger` の Client ID だけは、ファイルではなく変数に登録します（4）。

### アプリの言語に合わせて変えるもの

ほかのワークフローとスクリプトには、言語に関わることを書いていません（理由は [infra-0028](../adr/infra-0028-language-parts.md)）。

| ファイル | 変えるところ | 今の内容 |
| --- | --- | --- |
| `mise.toml` | 開発ツールの版、`build` と `versions` のコマンド | `node` と `pnpm`、`pnpm lint` や `pnpm build` など |
| `.github/actions/setup-toolchain/action.yml` | ライブラリの置き場所と、キャッシュの名前 | pnpm の置き場所と、`pnpm-lock.yaml` |
| `.github/scripts/pr-impact/files-to-review.jq` | 先頭の、アプリのテストの場所 | `test/` の `.test.ts` |
| `.github/dependabot.yml` | パッケージの種類 | `npm` |
| `.devcontainer/` | VS Code の拡張機能、保存する場所 | Vue の拡張機能、pnpm の置き場所 |
| `.github/scripts/project-map/collect.jq`、`docs/map/extra.json` | 構成の地図の、アプリの部分 | Vue と TypeScript のファイル |
| `CLAUDE.md`、`README.md`、`docs/rules/testing.md` | アプリの説明と、テストの決まり | Nuxt の説明 |

## 2. GitHub App を用意する

| App | 使うところ | 権限 |
| --- | --- | --- |
| `kakehashi-ai` | commit、push、PR の作成、返信 | Contents、Issues、Pull requests: Read and write。Actions: Read-only |
| `kakehashi-reviewer` | AI レビューの指摘 | Contents: Read-only。Pull requests: Read and write |
| `kakehashi-merger` | 影響の小さい PR のマージ | Contents: Read and write |

- **同じ持ち主のリポジトリ**: 今の App をそのまま使えます。App の「Install App」の設定で、リポジトリを足します。鍵は、リポジトリごとに新しく作ります。漏れたときに、その鍵だけを無効にするためです。
- **別の持ち主や Organization**: App を新しく作ります。作り方は [Claude 用の GitHub App](github-app.md#作り方) と同じです。

## 3. スクリプトで設定を作る

[setup-repository.sh](../../.github/scripts/setup-repository/setup-repository.sh) が、次の設定をまとめて作ります。決めた内容と理由は、スクリプトの中に書いてあります。

| 種類 | 内容 |
| --- | --- |
| リポジトリ | 機能、マージの方法、Issue と PR を作れる人、Pages |
| 脆弱性の検査と通知 | Dependabot、秘密の文字列の検査、非公開の報告、CodeQL |
| GitHub Actions | 使ってよい Action、標準のトークンの権限、外部の人の PR の承認 |
| Environment | 6つの Environment。`main` のワークフローからだけ使える |
| `main` の保護 | 「人間の承認」と「main の保護」 |

1. 管理者のアカウントで `gh` にログインし、**新しいリポジトリのフォルダ**で実行する。使ってよい Action の一覧を、そのフォルダのワークフローから作るため
2. 違いを調べる。`--apply` を付けなければ、何も変えない

   ```bash
   export MERGER_APP_ID=<kakehashi-merger の App ID（数字）>
   bash .github/scripts/setup-repository/setup-repository.sh <持ち主>/<リポジトリ>
   ```

3. 表示された違いを直してよければ、`--apply` を付けて実行する

   ```bash
   bash .github/scripts/setup-repository/setup-repository.sh <持ち主>/<リポジトリ> --apply
   ```

- `--apply` には `MERGER_APP_ID` が必要です。指定がなければ、自動マージの App の許可を外さないように、何も変えずに終わります。
- 自動マージを使わないなら、`MERGER_APP_ID` を `0` にします。`KAKEHASHI_MERGER_PRIVATE_KEY` と `KAKEHASHI_MERGER_CLIENT_ID` の登録（4）も要りません。
- 前に設定したリポジトリで実行するときは、先に手元の `main` を `git pull` で最新にします。古いままだと、使ってよい Action の一覧が古い内容に戻ります。
- 鍵はまだ登録していないので、「登録が必要なシークレットか変数があります」と出て、終了コードは 1 になります。
- 「失敗」と出た設定があれば、上に出た GitHub のエラーを直し、もう一度実行します。同じ設定は書き込まないので、何度実行してもかまいません。
- CodeQL は、反映に数分かかります。直後に調べると「違う」と出ることがあります。
- 「人間の承認」と「main の保護」には、Copilot が作った PR に承認を1人多く求める設定もあります。スクリプトでは指定していません。

ラベルは、`main` に push すると `sync-labels.yml` が作るので、何もしません。評価の記録を残す `metrics` ブランチも、最初の記録のときに自動でできます。

## 4. 鍵と変数を登録する

値はどこからもコピーできないので、発行し直します。**鍵の値は、ファイル、Issue、チャットに書きません。**

### Environment のシークレットと変数

| Environment | 名前 | 種類 | 値の用意の仕方 |
| --- | --- | --- | --- |
| `ai-implement` | `CLAUDE_CODE_OAUTH_TOKEN` | シークレット | 自分の端末で `claude setup-token` を実行する |
| `ai-publish` | `KAKEHASHI_AI_PRIVATE_KEY` | シークレット | `kakehashi-ai` の `.pem` の中身 |
| `ai-review` | `KAKEHASHI_REVIEWER_PRIVATE_KEY` | シークレット | `kakehashi-reviewer` の `.pem` の中身 |
| `auto-merge` | `KAKEHASHI_MERGER_PRIVATE_KEY` | シークレット | `kakehashi-merger` の `.pem` の中身 |
| `auto-merge` | `KAKEHASHI_MERGER_CLIENT_ID` | 変数 | App の「General」の Client ID |
| `langfuse` | `LANGFUSE_SECRET_KEY` | シークレット | Langfuse に新しいプロジェクトを作り、API キーを発行する |
| `langfuse` | `LANGFUSE_PROJECT_ID` | 変数 | Langfuse の画面の URL の `/project/` の後ろ |
| `langfuse` | `TRANSCRIPT_PRIVATE_KEY` | シークレット | [やり取りの文章を開く鍵](github-actions.md#やり取りの文章を開く鍵)のコマンドで作る |

`github-pages` には何も登録しません。

### リポジトリの変数

| 名前 | 値 | なくても動くか |
| --- | --- | --- |
| `TRANSCRIPT_CERTIFICATE` | `TRANSCRIPT_PRIVATE_KEY` と同じコマンドで登録される | 動く。やり取りの文章が残らない |
| `CLAUDE_MAX_PARALLEL` | 同時に動かす Claude の数 | 動く。1件ずつになる |
| `AUTO_MERGE` | `on` | 動く。自動マージをしない。**5 の確認が終わるまで登録しない** |

### 足りないものを確かめる

3 の「違いを調べる」のコマンドをもう一度実行します。最後に「設定も鍵も、すべてそろっています」と出れば、終わりです。確かめるのは名前があることだけで、値が正しいかは 5 で確かめます。

### 手元の環境

- `kakehashi-ai` の鍵を devcontainer に置く（[置き方](github-app.md#秘密鍵の置き場所)）
- `gh auth login` で、管理者のアカウントにログインする

## 5. 動きを確かめる

次の順に確かめます。前のものが動かないと、後のものも動きません。

1. PR を1つ作り、CI が成功し、AI レビューが付く
2. Issue に「Issue_Workflows実行依頼」を付けると、PR ができる
3. PR の行にコメントすると、AI が直して返信する
4. CI とレビューが終わった PR に、「PR_確認待ち」と、「PR_影響小」か「PR_要確認」が付く
5. 「PR_影響小」が正しく付くことを数件で確かめてから、`gh variable set AUTO_MERGE --body on` で自動マージを始める

毎日の改善（`daily-improve.yml`）は、`main` に入った次の日の朝6時から自動で動きます。準備が終わるまで止めるときは、Actions の画面で「Disable workflow」を選びます。
