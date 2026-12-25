# infra-0016: 自動修正と競合の解消では、Claude を auto mode で動かす

- 状態: 承認
- 日付: 2026-12-22

## 決めたこと

自動修正（`ai-fix.yml`）と競合の解消（`ai-resolve-conflict.yml`）では、claude-code-action の `claude_args` に `--permission-mode auto` を指定します。自動実装（`ai-implement.yml`）と同じ動き方になります。auto mode では、許可の一覧にない操作も、Claude Code の安全の判断を通れば許可されます。

指定が抜けると、`test-ai-fix.sh` と `test-ai-resolve-conflict.sh` が CI で失敗します。

## 背景

[infra-0014](infra-0014-claude-trust-ai-prs.md) で PR の信用の確認を止めた後も、自動修正は #71 で `docs/TODO.md` を書き換えられませんでした。実行の記録では、Edit（`docs/TODO.md`）と、Bash の `ls` が拒否されていました。

claude-code-action（v1、コミット `bbf0250` の `src/modes/permission-mode.ts`）は、ふつうは auto mode で Claude を動かします。ただし、`allowed_bots` を指定した実行は、auto mode にならず、許可の一覧にある操作しか通しません。

- 自動実装は `allowed_bots` を指定していないので、auto mode で動き、拒否は0件です。
- 自動修正は、`kakehashi-reviewer[bot]` の指摘でも動くように、`allowed_bots: kakehashi-reviewer` を指定しています。
- 競合の解消は、`pr-conflict-scan.yml` が送ったイベントで動くように、`allowed_bots: github-actions` を指定しています（[infra-0015](infra-0015-resolve-conflict-dispatch.md)）。

`.claude/settings.json` は Bash、Edit、Write を許可していますが、自動修正ではこの許可が効きませんでした。効かない理由は未確認です。

## 検討した選択肢

| 選択肢 | 良い点 | 悪い点 | 結果 |
| --- | --- | --- | --- |
| `--permission-mode auto` を指定する | 自動実装と同じ動き方になる。action の説明（`docs/security.md`）も、`allowed_bots` を使う実行で auto mode にする方法として挙げている | 許可の一覧にない操作も、Claude Code の安全の判断で通る。判断は Claude Code に任せることになる | 採用 |
| `--allowedTools "Bash,Edit,Write"` を指定する | 許可する操作が決まっていて、動きが変わらない | Bash のコマンドを、安全の判断なしにすべて許可する。自動実装より緩くなる | 不採用 |
| `--permission-mode acceptEdits` を指定する | ファイルの書き換えだけを許可する | `./gradlew build` と `ls` などの Bash は拒否されたままで、直した結果を確かめられない | 不採用 |
| `allowed_bots` を外す | 何も足さずに auto mode になる | 自動修正は `kakehashi-reviewer[bot]` の指摘で、競合の解消は `github-actions[bot]` が送ったイベントで動かなくなる | 不採用 |
| Claude を動かすステップを、共通の composite action にまとめる | 設定を1か所で変えられる | 4つのワークフローで共通なのは、トークン、モデル、回数の上限、permission mode くらいで、指示、返す形、禁止するツールは違う。自動修正は PR の版を取り出してから Action を使うので、Action を作る前の PR では、そのファイルがなく失敗する | 不採用 |

## 影響

- 自動修正と競合の解消で、Claude がファイルを書き換え、`./gradlew build` で確かめられるようになる見込みです。GitHub 上で確かめるのは、マージした後です（未確認）。
- `--disallowedTools` に書いた禁止（`git push`、`.github/` と `.claude/` の書き換えなど）は、auto mode でも効きます。
- AI レビュー（`ai-review.yml`）も `allowed_bots` を指定していますが、読むだけなので変えません。

## 見直す条件

- `.claude/settings.json` の許可が効かない理由が分かったとき。
- claude-code-action が、`allowed_bots` を指定した実行の既定を変えたとき。
