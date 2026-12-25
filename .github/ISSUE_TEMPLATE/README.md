# .github/ISSUE_TEMPLATE/

Issue 作成フォームの定義。[ai-task.yml](ai-task.yml) 1つだけで、「AI に作業を頼む」ための専用フォームです。

## フォームの項目と、使われ方

```mermaid
flowchart TD
    subgraph form["ai-task.yml のフォーム"]
        G["目的\n(何のために、何を作りたいか)"]
        D["作るもの・変更するもの\n(ファイル名や場所)"]
        AC["完了の条件\n(箇条書き)"]
        OOS["やらないこと\n(触ってほしくない範囲)"]
    end

    G --> Body["Issue本文\n（title/bodyとしてまとめて保存される）"]
    D --> Body
    AC --> Body
    OOS --> Body

    Body --> Prompt["ai-implement.yml が\nそのままClaude Codeへの\nプロンプトに埋め込む"]
```

「目的」「作るもの・変更するもの」「完了の条件」は必須、「やらないこと」は任意です。この4項目で入力を揃えることで、[../../CLAUDE.md](../../CLAUDE.md) の「Issueに書かれたことだけを行う」「やらないことには触らない」というルールを、Issueの時点から成立させやすくしています。

## AI が作る Issue の形式

フォームは、GitHub の画面で Issue を作るときにしか使われません。AI の報告から自動で作る Issue は、[../followup-issue.md](../followup-issue.md) の見出しに合わせます。フォームの4項目に「判断してほしいこと」と「回答欄」を加えたものです。フォームの項目名を変えるときは、`followup-issue.md` の見出しも同じ名前に直します。
