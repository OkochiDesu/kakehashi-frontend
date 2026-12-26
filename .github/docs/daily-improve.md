# 毎日の改善（daily-improve.yml）

毎日1回、Claude がリポジトリを見直し、直すところを1つ選んで PR まで作る [daily-improve.yml](../workflows/daily-improve.yml) の、流れと設計の理由です。

```mermaid
flowchart TD
    A(["毎日6時（日本時間）\nor 手動の実行"]) --> B{"ジョブ: select\n前の改善の Issue が\n開いている?"}
    B -- はい --> Z(["今日は何もしない"])
    B -- いいえ --> C["ジョブ: propose\nClaude が直すところを1つ選ぶ\n（読むだけ）"]
    C --> D{"ジョブ: create\n直すところがある?"}
    D -- いいえ --> Z
    D -- はい --> E{"頼んでよい範囲?"}
    E -- いいえ --> F(["失敗で終わる。\nIssue は作らない"])
    E -- はい --> G["Issue を作り、\n自動実装（ai-implement.yml）を始める"]
    G --> H(["PR ができる。\n影響が小さければ自動でマージし、\nほかは人間が確認してマージ"])
```

## 人間がすること

| 場面 | すること |
| --- | --- |
| PR に「PR_確認待ち」が付いた | ほかの PR と同じように確認してマージする。Issue は自動で閉じる。[自動マージ](auto-merge.md)が有効なら、「PR_確認不要」の PR は何もしなくてよい |
| 改善が要らない | PR を閉じ、Issue を「Close as not planned」で閉じる。同じ改善は、次から選ばないように Claude に伝わる |
| しばらく止めたい | [Actions の画面](https://github.com/OkochiDesu/kakehashi-frontend/actions/workflows/daily-improve.yml)の「…」から「Disable workflow」を選ぶ |

**PR だけを閉じて Issue を残すと、次の日からの改善が止まります。**

## 頼んでよい範囲

[影響レベル](pr-impact.md#影響レベル)が小のファイルのうち、文書とテストだけです。同じ条件のファイル（`files-to-review.jq`）を使うので、レベルの分け方を変えるとここも変わります。

次のファイルは、レベルが小でも変えません。

- `docs/TODO.md`: 人間が決めた予定のため
- `.github/` のラベルの一覧とひな形（`.github/docs/` と `.github/status.md` は変えてよい）: 毎日の改善の対象を、文書とテストに限っているため

## 設計の理由

| 決めたこと | 理由 |
| --- | --- |
| 前の改善の Issue が開いていれば始めない | 人間の確認が追いつかないまま、PR が増えるのを防ぐため |
| 選ぶ Claude には、読む道具だけを渡す | Issue の作成と自動実装の開始を、範囲を確かめた後のスクリプトだけが行うようにするため |
| 当てはまるものがない日は、何も作らない | 要らない変更を無理に作らせないため |
| 構成の地図の説明（`docs/map/extra.json`）は変えず、足りないことも報告させない | テストを足すたびに、確認用の Issue が増えるため。地図には、説明のないテストとして出る |

人間のラベルなしで始める理由は [infra-0025](../../docs/adr/infra-0025-daily-improve.md) にあります。
