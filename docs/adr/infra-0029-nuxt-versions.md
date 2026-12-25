# infra-0029: Node.js は最新の LTS、TypeScript は 6 にし、検査とテストは ESLint、vue-tsc、Vitest で行う

- 状態: 承認
- 日付: 2026-12-25

## 決めたこと

| 使うもの | 版 | 選んだ理由 |
| --- | --- | --- |
| Node.js | 26 | 最新の LTS で、Nuxt が対応している |
| pnpm | 12 | Nuxt の公式の道具（`nuxi`）が対応している。ライブラリが入れるときに動かすスクリプトを、許したものだけにできる |
| Nuxt | 4.7 | 最新の安定版 |
| TypeScript | 6.0 | 7 には、書き方の検査と型の検査の道具が対応していない |

- 書き方は ESLint（`@nuxt/eslint`）、型は vue-tsc、テストは Vitest と `@nuxt/test-utils` で確かめます。
- すべて `mise run build` に入れ、CI と Claude が同じ検査をします。

## 背景

kakehashi のフロントエンドを Nuxt で作ります。AI が実装するので、間違いを機械で見つける検査を、最初から入れます。

## 検討した選択肢

| 選択肢 | 良い点 | 悪い点 | 結果 |
| --- | --- | --- | --- |
| TypeScript 6 | すべての検査が動く | 最新ではない | 採用 |
| TypeScript 7 | 最新 | 試すと、ESLint の TypeScript 用の部品（8.77）と vue-tsc（3.4）がエラーで止まった | 不採用 |

## 影響

- Dependabot は、TypeScript の 6.1 以上への更新を PR にしません。対応したかは、人間が確かめます。
- 新しいライブラリが、入れるときにスクリプトを動かそうとすると、`pnpm install` が失敗します。`pnpm-workspace.yaml` に、許すかどうかを書きます。

## 見直す条件

- typescript-eslint と vue-tsc が、TypeScript 7 に対応したとき
