---
name: hidden-desktop-ui-check
description: デスクトップアプリ（WPF・WinForms など）の画面を、画面に映らない Windows の「別のデスクトップ」の中で起動・操作・撮影して確かめるスキル。使っている人の前面の窓・マウス・キー入力を奪わない。Claude がアプリを起動して画面を確認するとき、「画面を確認して」「起動して確かめて」「実際の画面で確認」「スクリーンショットを撮って」「ボタンを押して確認」「UI の動作確認」「マウスを奪わないで」「別のデスクトップで」などの指示で使用する。Web 画面には使わない（Claude のアプリ内のブラウザを使う）。
---

# 別のデスクトップで画面を確かめる

Claude がアプリの画面を起動・操作して確かめるときに、**使っている人の前面の窓・マウス・キー入力の先を奪わない**ための手順。

## 仕組み

- Windows の「デスクトップ」は窓を入れておく入れ物で、1 回のログインの中に複数作れる（管理者の確認画面やログイン画面も別のデスクトップ）
- 画面に映り、マウスとキー入力が届くのは表示中の 1 つだけ。**別のデスクトップの中で窓が前に出ても、使っている人の前面・マウス・キー入力は変わらない**
- **Win+Tab の仮想デスクトップとは別物。** 仮想デスクトップは同じデスクトップの見た目を切り替えているだけなので、前面を奪うのを防げない
- 表示を切り替える命令（SwitchDesktop）は使わない

実測（2026-11-25・セッションボード）: 23 秒の確認の間に使っている人のデスクトップ側を 206 回調べ、前面が確認用の窓だった回数 0・確認用の窓が見えた回数 0。
同じ方式の takumafoods の ui-probe（2026-11-09）: 134 秒・20,443 回調べて、前面 0・見えた 0・マウスの下 0。

## 道具（このスキルのフォルダの assets/）

スキルを読み込んだときに表示される「Base directory」の下の `assets/` にある。

| No | ファイル | 役割 |
|---|---|---|
| A1 | `Invoke-HiddenDesktop.ps1` | 別のデスクトップを作り、その中でドライバ（確認の手順のスクリプト）を動かして待つ。中のプロセスはジョブにまとめ、終わったとき・時間切れのときにまとめて止める。最後にドライバのログを表示する |
| A2 | `UiProbe.psm1` | ドライバから使う部品。アプリの起動、ボタンを押す、タブ・項目を選ぶ、入力欄に値を入れる、画面の文字を読む、撮影を頼む、ログを書く。**操作はすべて UI Automation で行い、マウスもキーも送らない** |
| A3 | `Probe-Template.ps1` | ドライバのひな形 |

`references/wpf-capture-hook.md` は、WPF アプリに「確認用の起動（`--probe`）」と「撮影の口」を足す方法。

## 手順

1. **案件に既に仕掛けがあるか確かめる。** `tools/ui-probe/` や `--probe` があれば、その README に従う
   （例: SessionManagementTool の `tools/ui-probe/README.md`・takumafoods の `tools/ui-probe/README.md`）
2. **確認用の出力先にビルドする。** 使っている人が同じアプリを起動していると、普段の出力先はロックされている
   ```powershell
   dotnet build <プロジェクト>.csproj -nologo -p:BaseOutputPath=bin\probe\
   ```
3. **撮影が要るか決める。** 画面の文字・ボタンの有効無効・件数を読むだけなら要らない。
   要るのにアプリに撮影の口が無ければ、`references/wpf-capture-hook.md` を案件に足す提案をし、**承認を得てから**足す
4. **ドライバを用意する。** 案件の `tools/ui-probe/` に `UiProbe.psm1` と `Probe-Template.ps1`（名前を変える）を写し、手順を書く。
   続けて使う案件では `Invoke-HiddenDesktop.ps1` も写してコミットしておく（プラグインのフォルダはバージョンで変わるため）
5. **PowerShell ツールから動かす**
   ```powershell
   & "<assets>\Invoke-HiddenDesktop.ps1" -Script "<案件>\tools\ui-probe\Probe-App.ps1" -TimeoutSec 240 -Arguments @(
       '-OutDir', "$env:TEMP\app-probe", '-ExePath', "<案件>\src\App\bin\probe\Debug\net10.0-windows\App.exe")
   ```
   Bash や `pwsh -File` から呼ぶときは、配列を渡せないので `-ArgumentLine '-OutDir "C:\temp\probe" -ExePath "..."'` を使う
6. **結果を読む。** 終わるとドライバのログが表示される。撮影した PNG は Read で見る。終了コード 0 以外は失敗（124 は時間切れ）

## 使わない操作

次の操作は、別のデスクトップの中から送っても使っている人の画面に届くおそれがあるか、前面を奪うので使わない。

- マウスの移動・クリック（SetCursorPos・mouse_event・SendInput）
- キー入力の送信（SendKeys・SendInput・keybd_event）
- 窓を前に出す（SetForegroundWindow・AppActivate）
- 使っている人のデスクトップでの `Start-Process`（窓が前に出てキー入力の先を取る）

**別のデスクトップで確かめられないもの**（実際のキー入力・IME・ホバー・ドラッグで起きること）を確かめる必要があるときは、
使っている人の許可を取ってから、使っている人のデスクトップで起動する。断られたら、ビルドまでで止めて起動コマンドを示す。

## 落とし穴

| No | 内容 | 対処 |
|---|---|---|
| B1 | UI Automation は同じデスクトップの窓にしか届かない | 操作するスクリプト（ドライバ）も別のデスクトップの中で動かす（A1 がそうする） |
| B2 | 別のデスクトップは画面に合成されないので、OS 側の撮影（PrintWindow）は真っ白になる | アプリ自身に描かせる（WPF は `RenderTargetBitmap`。references/wpf-capture-hook.md）。撮影は窓の中身だけで、枠とタイトルは写らない |
| B3 | アプリが確認のメッセージを出すと、見えないまま止まる | `--probe` ではメッセージを出さずファイルに書く。止まっても `-TimeoutSec` でジョブごと止まる（終了コード 124） |
| B4 | 確認用に起動したアプリが、使っている人のデータ（設定・保存ファイル）を書き換える | `--probe` でデータの置き場を確認用のフォルダに分ける。実データで確かめたいときは写してから起動する |
| B5 | 使っている人が同じアプリを起動していると、ビルドが exe のロックで失敗する | 確認用の出力先（`-p:BaseOutputPath=bin\probe\`）にビルドする。使っている人のアプリは止めない |
| B6 | `Start-Process`（シェル経由）で起動すると、別のデスクトップに入らないことがある | `Start-ProbeApp`（シェルを通さない `Process.Start`）で起動する |
| B7 | `pwsh -File` からは配列の引数を渡せない（`--` も効かない） | PowerShell ツールから `& ... -Arguments @(...)` で呼ぶ。外から呼ぶときは `-ArgumentLine` |
| B8 | 名前で探した要素が、ボタンそのものではなく中の文字（Text）のことがある | `Invoke-UiButton`・`Select-UiItem` は親をたどって押せる要素を探す。押せる要素に `AutomationProperties.Name` を付けておくと確実 |
| B9 | カードなど、Border に MouseBinding で付けたクリックは UI Automation から押せない | 押せる要素は Button にする（キーボードでも操作できるようになる） |
| B10 | プロセスの `MainWindowHandle` が、アプリの窓ではなく IME の小さな窓（class=`UAC_InputIndicatorOverlayWnd`）を指すことがある。そこから探すと要素が1つも見つからない（2026-12-04 takumafoods の WPF で実際に起きた） | `Get-ProbeWindow` を使う（プロセスの最上位の窓から IME の窓を除いて探す。窓が複数あるときは `-Title` で選ぶ）。`AutomationElement.FromHandle($p.MainWindowHandle)` を直接書かない |

## 影響が無いことを確かめたいとき

ドライバを動かしている間、使っている人のデスクトップ側で `GetForegroundWindow` と `EnumWindows`（見えている窓）を 100ms ごとに調べ、
確認用に起動したプロセスの窓が出てこないかを数える。実測の数字（上の「仕組み」）はこの方法で取った。
