# GitHub Actions の仕組みと、トークンの守り方

- 最後に確認した日: 2026-12-22

## ワークフローと Action

- **ワークフロー**: `.github/workflows/` に置く、自動処理の手順書。GitHub のサーバーで動く
- **Action**: ワークフローの `uses:` で呼び出す部品。多くは他人のリポジトリにあり、実行するたびにダウンロードされる

```
uses: anthropics/claude-code-action@v1
      作者       リポジトリの名前   ラベル
```

`.claude/skills/` のスキルは、このリポジトリにあるファイルなので、勝手には変わりません。

## ラベルとコミット ID の違い

`@v1` のようなラベルは、作者が後から別の中身に付け替えられます。コミット ID は中身ごとに決まるため、付け替えられません。

```
ラベルで指定したとき
  @v1 ──→ 中身A（安全）
  @v1 ──→ 中身B（盗む）   作者のアカウントを乗っ取った人が付け替える
                          こちらのファイルは変わらないので気づけない

コミット ID で指定したとき
  @a1b2c3… ──→ 中身A      付け替えられても、中身Aのまま
                          変えるには、このリポジトリの PR が必要
```

## 指定の仕方

| 作者 | 指定 | 今使っているもの |
| --- | --- | --- |
| GitHub（`actions/`）と Anthropic（`anthropics/`） | ラベル | `actions/checkout`、`actions/cache`、`actions/upload-artifact`、`actions/download-artifact`、`actions/create-github-app-token`、`actions/upload-pages-artifact`、`actions/deploy-pages`、`anthropics/claude-code-action` |
| そのほか（個人、OSS、ベンチャーなど） | コミット ID。後ろに版をコメントで書く | `jdx/mise-action`、`devcontainers/ci`、`marocchino/sticky-pull-request-comment`、`crazy-max/ghaction-github-labeler` |

```yaml
uses: <作者>/<リポジトリの名前>@<40桁のコミット ID> # v4.0.0
```

- GitHub の「すべての Action をコミット ID で指定しないと動かない」設定は使えません。ラベルの Action も止まるためです。代わりに、使ってよい Action の一覧へ、そのほかの Action をコミット ID 付きで登録します。
- 使ってよい Action の一覧は、Settings > Actions > General にあります。`oven-sh/setup-bun` も登録しています。`claude-code-action` が中で使うためです。
- コミット ID を更新するときは、使ってよい Action の一覧にも、新しい ID を画面で足します。古い ID は、マージした後に手元の `main` を `git pull` で最新にし、[設定用のスクリプト](new-repository.md#3-スクリプトで設定を作る)を、手順のとおり `MERGER_APP_ID` を設定して `--apply` 付きで実行すると消えます。一覧にない ID の Action は動かず、CI が失敗します。
- 更新の PR は、Dependabot が月1回作ります（`.github/dependabot.yml`）。

## main の保護

設定が決めた内容のままかは、[設定用のスクリプト](new-repository.md#3-スクリプトで設定を作る)で調べられます。Environment と、使ってよい Action も一緒に調べます。

Settings > Rules > Rulesets で設定しています。自動マージの[準備](../../.github/docs/auto-merge.md#準備)をすると、「main の保護」と「人間の承認」の2つに分かれます。

- PR を通さない変更、強制 push、削除を禁止する
- マージには、1人の承認、すべての指摘の解決、CI（`ci.yml` の `check` ジョブ）と、人間の作業の検査（`human-tasks.yml` の `human-tasks` ジョブ）の成功が必要
- 管理者（リポジトリの持ち主）だけは、PR の画面から承認なしでマージできる。自分で作った PR は自分で承認できないため。直接の push は、管理者もできない

Claude の PR は bot が作るので、この例外を使わず、承認してからマージします。

影響の小さい PR だけは、マージ専用の App `kakehashi-merger` が承認なしでマージします。飛ばせるのは「人間の承認」だけで、CI の成功と指摘の解決は飛ばせません。

## Environment の作り方

リポジトリの Settings > Environments で、次の5つを作ります。どれも「Deployment branches and tags」で「Selected branches and tags」を選び、`main` だけを追加します。

| Environment | シークレット | 使うジョブ |
| --- | --- | --- |
| `ai-publish` | `KAKEHASHI_AI_PRIVATE_KEY`（GitHub App `kakehashi-ai` の `.pem` の中身すべて） | push、PR の作成、返信をする、`ai-implement.yml`、`ai-fix.yml`、`ai-resolve-conflict.yml` の `publish` |
| `ai-review` | `KAKEHASHI_REVIEWER_PRIVATE_KEY`（GitHub App `kakehashi-reviewer` の `.pem` の中身すべて） | PR に指摘を書く、`ai-review.yml` の `publish` |
| `langfuse` | `LANGFUSE_SECRET_KEY`（Langfuse のプロジェクトの API キーのうち、`sk-lf-` で始まる秘密の鍵）、`TRANSCRIPT_PRIVATE_KEY`（下の「やり取りの文章を開く鍵」） | 評価の数字と、やり取りの文章を送る、`record-metrics.yml` の `send` |
| `auto-merge` | `KAKEHASHI_MERGER_PRIVATE_KEY`（GitHub App `kakehashi-merger` の `.pem` の中身すべて） | 影響の小さい PR をマージする、`pr-ready.yml` の `merge` |

`langfuse` には、変数（Environment variables）`LANGFUSE_PROJECT_ID` も登録します。Langfuse の画面の URL の `/project/` の後ろにある、プロジェクトの ID です。`auto-merge` には、変数 `KAKEHASHI_MERGER_CLIENT_ID`（App の Client ID）を登録します。

ほかに `github-pages` があります。Settings > Pages の「Source」を「GitHub Actions」にすると GitHub が作るもので、`project-map.yml` の `deploy` ジョブが使います。シークレットは登録しません。

分けるのは、Claude を動かすジョブから App の秘密鍵を使えないようにし、書き込むジョブにも自分の App の鍵だけを渡すためです。リポジトリ全体のシークレットには登録しません。どのブランチのワークフローからも読めてしまうためです。

### やり取りの文章を開く鍵

Claude とのやり取りの文章は、公開される成果物を通るので、暗号化して渡します。閉めるための証明書は誰に見られてもよく、開ける鍵は `langfuse` だけに置きます。

次のコマンドを自分の端末で実行すると、2つを作って GitHub に登録し、手元の鍵を消します。

```bash
dir=$(mktemp -d)
openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -subj "/CN=kakehashi-transcript" \
  -keyout "$dir/private.pem" -out "$dir/certificate.pem"
gh secret set TRANSCRIPT_PRIVATE_KEY --env langfuse --repo OkochiDesu/kakehashi-frontend < "$dir/private.pem"
gh variable set TRANSCRIPT_CERTIFICATE --repo OkochiDesu/kakehashi-frontend < "$dir/certificate.pem"
rm -r "$dir"
```

- 証明書はリポジトリの変数に登録します。登録しなければ、文章は残さず、数字と道具だけを記録します。
- 鍵をなくしたときは、同じコマンドで作り直します。作り直す前の文章は、まだ送っていなければ読めなくなります。

鍵が漏れたときは、次の順に対応します。

1. 上のコマンドで、鍵を作り直す。
2. 前の鍵で開ける成果物を、次のコマンドで消す。使用量の成果物も消えるので、まだ記録していない PR の使用量は残らない。

```bash
repo=OkochiDesu/kakehashi-frontend
gh api --paginate "repos/$repo/actions/artifacts?per_page=100" \
  --jq '.artifacts[] | select(.name | test("^(usage-(pr|issue)-[0-9]+|metrics)$")) | .id' > ids.txt
while read -r id; do gh api -X DELETE "repos/$repo/actions/artifacts/$id"; done < ids.txt
rm ids.txt
```

すでにダウンロードされた文章は、取り戻せません。

## Claude のモデル

Claude が動くワークフローは、すべて Opus 5.6（`claude-opus-5-6`）を使います。書いてある場所は次の7つで、変えるときはすべて直します。

- `ai-implement.yml`、`ai-review.yml`、`ai-fix.yml`、`ai-resolve-conflict.yml`、`daily-improve.yml` の `--model`（`ai-review.yml` は、記録に使う `MODEL` も）
- 自動実装のレビュー役 `.claude/agents/goldfish-review.md` の `model`

`opus` のような短い名前は使いません。どの版になるかは、`claude-code-action` が入れる Claude Code の版で変わるためです（2026-12-22 には、`opus` で Opus 5.5 が使われた）。

## Claude の同時実行の数

自動実装、自動修正、競合の解消、毎日の改善で、Claude が同時に動く数の上限を、リポジトリの変数 `CLAUDE_MAX_PARALLEL` で変えられます。

- 変える場所: リポジトリの Settings > Secrets and variables > Actions の「Variables」タブ。シークレットではないので、「Secrets」タブには登録しません。
- 値: 1以上の整数。未設定なら1（1件ずつ動く）です。それ以外の値にすると、Claude を動かす前に止まり、直し方が表示されます。
- 効き方: Issue か PR の番号を値で割った余りで、列を分けます。同じ列は1件ずつ動くので、上限まで同時に動くとは限りません（例: 3にすると、#51 と #54 は同じ列）。
- 毎日の改善（`daily-improve.yml`）で直すところを選ぶ Claude は、Issue も PR もまだないので、実行の番号（`GITHUB_RUN_NUMBER`）で列を決めます。
- 変えた値は、その後に始まった実行から効きます。すでに順番待ちのジョブは、前の値で決めた列のまま動きます。

コマンドで変えるときは、`gh variable set CLAUDE_MAX_PARALLEL --body 2` を実行します。値を確かめるときは `gh variable list` を、消して1に戻すときは `gh variable delete CLAUDE_MAX_PARALLEL` を実行します。

## 誰から、何で守るか

```
攻撃する人                 入口                             止める仕組み
────────────────────────────────────────────────────────────────────────
Action の作者を            ラベルを付け替える               コミット ID で指定
乗っ取った人

偽物の Action を作る人     似た名前の Action を使わせる     使ってよい Action の一覧

招待した人・AI             別のブランチに、盗む             Environment
                           ワークフローを書く               （main だけが読める）

招待した人・AI             main のワークフローを            main の保護
                           直接書き換える                   （PR と承認が必須）

知らない人                 Issue を作って Claude を動かす   作れる人と起動できる人の制限
```

Issue から起動するときと、CI の終了をきっかけに起動するとき（`workflow_run`）は、どのブランチで作業していても、必ず `main` のワークフローが使われます。PR のレビューの送信（`pull_request_review`）で起動するときは、PR の版が使われ、上の Environment は使えません。

## 参考

- [Action を安全に使う方法（GitHub Docs）](https://docs.github.com/en/actions/reference/security/secure-use)
