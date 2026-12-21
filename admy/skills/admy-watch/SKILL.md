---
name: admy-watch
description: 作業が外部の結果待ち（GitHub の Issue・PR への返事、CI の結果、メール・Teams の返事、ファイルの出来上がりなど）で止まったときに、アドミーさん（ローカル常駐タスク管理者）の監視対象として台帳に登録するスキル。「アドミーさんで監視」「アドミーさんに登録」「返事が来たら教えて」「CI が終わったら知らせて」「監視して」「司令塔に登録」などの指示や、ユーザーが「はい」と答えて登録を承認したときに使用する。登録すると、結果が来たときにアドミーさんのセッションとこのセッションに知らせが届く。
---

# アドミーさんの監視に登録する

アドミーさんは、`%USERPROFILE%\Claude司令塔` の台帳（`tasks.json`）でタスクを管理し、
監視（`watch`）付きのタスクを5分ごとに確かめるローカルの仕組み。結果が来ると、
アドミーさんのセッションが台帳を更新し、登録元のセッション（このセッション）に `SendMessage` で知らせる。

## 1. いつ提案するか

作業が**外部の結果待ちで止まる**とき、ユーザーに聞く。ユーザーが「監視して」と頼んだときは聞かずに 3. へ進む。

- 例: 「担当者から返事が来たら Issue を閉じます」「CI が通ったらマージ」「先方からメールで回答が来たら反映」
- 聞き方: 終わりの確認（`wrap_up` の質問とボタン、または `AskUserQuestion`）で、
  「<何を>をアドミーさんで監視しますか？」と1問だけ聞く。ボタンは「監視する」「しない」
- 提案しない: いまこのセッションで確かめられること、数分で終わる待ち、ユーザーが既に断ったこと

## 2. 監視の種類を決める

**Claude を使わずに確かめられる種類を優先する。** `ai_check` は、それができないときだけ使う。

| type | 使う場面 | 必須の指定 |
|---|---|---|
| `github_comment` | Issue・PR に誰かがコメントするのを待つ | `repo`（owner/name）、`issue`（番号）、`since`、`authors`（GitHub のログイン名。省略で誰でも） |
| `github_pr_checks` | PR の CI が全部終わるのを待つ | `repo`、`pr` |
| `file` | ファイルができる（`exists`）・更新される（`changed`）のを待つ | `path`、`condition` |
| `ai_check` | メール・Teams の返事など、スクリプトで確かめられないもの | `question`、`since`、`tools` |

共通（任意）: `interval_minutes`（既定 スクリプト系 5 分・`ai_check` 60 分）、`expires_at`（監視の期限）。

- `since` は「この時刻より後に来たものを探す」時刻。返事を待つなら、**質問したコメント・メールの投稿時刻**にする。
  タイムゾーン付き ISO 8601（例 `2026-12-21T10:58:56+09:00`）
- GitHub のログイン名は推測しない。`gh api repos/<owner>/<name>/issues/<番号>/comments --jq '.[].user.login'` や
  Issue の作成者・担当者から取る
- `ai_check` の `question` には、**数えないもの**を必ず書く（例: 「GitHub の自動通知メール（notifications@github.com）は数えない」
  「この Issue 以外の件は数えない」）。絞らないと関係のないメールを「変化あり」と判定する
- `ai_check` の `tools` は読み取りに要る MCP だけ（例: メール・Teams なら `["mcp__claude_ai_Microsoft_365"]`）。
  費用は1回 0.004〜0.006 USD 程度で、1日の上限はアドミーさん側で決めてある

## 3. 登録する

1. 自分のセッション ID を取る: `mcp__ccd_session_mgmt__get_session` に `"self"` を渡し、`sessionId`（`local_…`）を使う。
   取れないとき（デスクトップアプリ以外）は `-OriginSession` を省く
2. `add-task.ps1` を実行する。監視の指定は JSON 1行で `-WatchJson` に渡す（PowerShell の単一引用符で囲む）

```powershell
pwsh -NoProfile -File "$env:USERPROFILE\Claude司令塔\scripts\add-task.ps1" -Title "<何を待っているか。Issue 番号や相手の名前を入れる>" -Status waiting_external -WaitingFor "<誰から・何を>" -ResumeCondition "<来たら何をするか。例: 返事の内容から Issue を閉じてよいか判断して報告>" -WatchJson '<監視の指定 JSON>' -OriginSession <local_…> -Notes "<元の Issue の URL など>"
```

例（Issue #123 に担当者の返事を待つ）:

```powershell
pwsh -NoProfile -File "$env:USERPROFILE\Claude司令塔\scripts\add-task.ps1" -Title "#123 担当者の返答待ち" -Status waiting_external -WaitingFor "担当者（their-login）から #123 への返答" -ResumeCondition "返答が来たら閉じてよいか判断して報告" -WatchJson '{"type":"github_comment","repo":"owner/repo","issue":123,"authors":["their-login"],"since":"2026-12-21T10:58:56+09:00"}' -OriginSession <local_…> -Notes "https://github.com/owner/repo/issues/123"
```

例（先方からメールで回答が来るのを待つ）:

```powershell
pwsh -NoProfile -File "$env:USERPROFILE\Claude司令塔\scripts\add-task.ps1" -Title "取引先 仕様回答のメール待ち" -Status waiting_external -WaitingFor "取引先の担当者からの仕様回答メール" -ResumeCondition "回答が来たら内容を要約して報告" -WatchJson '{"type":"ai_check","question":"取引先の担当者（〇〇さん）から、画面レイアウトの仕様についての回答メールが届いているか。メールマガジンや自動通知、別件は数えない。","tools":["mcp__claude_ai_Microsoft_365"],"since":"2026-12-21T15:00:00+09:00","expires_at":"2026-12-28T18:00:00+09:00"}' -OriginSession <local_…>
```

3. 出力の「追加しました: task-…」を確かめる。エラーなら内容を直して再実行する
   （監視の指定の誤りは、どの項目が悪いかが表示される）
   - 「同じものを見ている未完了のタスクが既にある」で止まったら、**登録し直さない**。既にあるタスクの ID と
     登録元をユーザーに伝え、そのタスクで監視が続いていることを知らせる（`-AllowDuplicate` は、別に登録する
     理由をユーザーが認めたときだけ使う）
4. 必要なら、すぐ1回確かめる（返事がもう来ていないかを見る）:

```powershell
pwsh -NoProfile -File "$env:USERPROFILE\Claude司令塔\scripts\check-watch.ps1" -Force -TaskId <追加された task-…>
```

5. ユーザーに、登録したタスクの ID・何を監視するか・確認の間隔を短く伝える。
   **このセッションの作業は、結果を待たずにここで区切ってよい。**

## 4. 知らせを受けたとき

アドミーさんのセッションから `SendMessage` で「#123 に担当者の返事が来ました」のような知らせが届く。

- 知らせはアドミーさんの判断の要約。必要ならこのセッションで中身を確かめる（例: `gh issue view`）
- Issue を閉じる・コメントするなどの外部への操作は、**このセッションでユーザーの承認を得てから**行う
- GitHub の Issue・PR は、閉じればアドミーさんが自動で完了にする
- GitHub 以外（メールの返事待ちなど）で用が済んだら、下の 5. の手順で、このセッションで完了にする

## 5. 監視をやめる・完了にする

監視が要らなくなったとき（用が済んだ、別のタスクと重複している、待つのをやめた）は、**このセッションで済ませる**。
**ユーザーに「アドミーさんのパネルで押してください」「アドミーさんのセッションで伝えてください」と案内しない。**

1. 終わりの確認（`wrap_up` の質問とボタン、または `AskUserQuestion`）で、
   「task-… を完了にしますか？」（または「中止にしますか？（理由）」）と1問だけ聞く
   - 完了（`done`）: 完了条件（`done_criteria`）を満たしたとき。このセッションで確かめてから聞く
   - 中止（`cancelled`）: 待つのをやめた・重複している・不要になったとき
2. 「はい」なら実行する（自分のセッション ID は `get_session("self")` で取る）

```powershell
pwsh -NoProfile -File "$env:USERPROFILE\Claude司令塔\scripts\complete-task.ps1" -TaskId <task-…> -Status <done か cancelled> -Reason "<理由。例: task-… と重複のため>" -FromSession <local_…>
```

3. 出力の「完了にしました」「中止にしました」を確かめ、1行で伝える。アドミーさんのパネルは1分以内に読み直される
   - GitHub の Issue・PR がまだ開いているのに `done` にしようとすると止まる。閉じれば自動で完了になるので、
     待つか、監視をやめるだけなら `cancelled` にする（閉じずに完了にする理由をユーザーが認めたときだけ `-Force`）

台帳のタスクの一覧は `pwsh -NoProfile -File "$env:USERPROFILE\Claude司令塔\scripts\status.ps1"` で見られる。

## 注意

- 台帳 `tasks.json` を直接書き換えない。登録は `add-task.ps1`、完了・中止は `complete-task.ps1` だけで行う
- `add-task.ps1` はこのセッションの作業フォルダの外にあるため、実行時に許可の確認が出ることがある
- 監視の確認・AI 判定・通知はアドミーさん側が行う。このセッションで待ち続けたり、定期的に確かめ直したりしない
