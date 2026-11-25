<#
.SYNOPSIS
    ドライバ（別のデスクトップの中で動かす確認の手順）のひな形。
    案件の tools/ui-probe/ に UiProbe.psm1 と並べて写し、「ここに手順を書く」の所を書き換えて使う。

.PARAMETER OutDir
    撮影した PNG・アプリの確認用データを置くフォルダ

.PARAMETER ExePath
    起動するアプリの exe。使っている人が同じアプリを起動していても衝突しないよう、
    確認用の出力先にビルドしたもの（例: -p:BaseOutputPath=bin\probe\）を使う
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutDir,
    [Parameter(Mandatory)][string]$ExePath
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'UiProbe.psm1') -Force

$OutDir = [System.IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# アプリに撮影の口（--probe）があれば渡す。無ければ引数なしで起動し、撮影はしない（references/wpf-capture-hook.md）
$app = Start-ProbeApp -Path $ExePath -Arguments @('--probe', $OutDir)
$window = Get-ProbeWindow -Process $app
$exitCode = 0

try {
    # ---- ここに手順を書く ----------------------------------------------
    # 例: 読み込みが終わるまで待つ（画面の文字で判断する）
    Wait-UiCondition -TimeoutSec 60 -Description '読み込みの完了' -Condition {
        (Get-UiTexts -Root $window) -contains '読み込みました'
    }
    [void](Request-AppCapture -ProbeDirectory $OutDir -Name '01-start')

    # 例: ボタンを押す・タブを選ぶ・入力欄に値を入れる（マウスもキーも使わない）
    Invoke-UiButton -Root $window -Name '検索'
    Select-UiItem -Root $window -Name '完了' -Contains
    Set-UiValue -Element (Find-UiElement -Root $window -Name '検索' -ControlType Edit) -Value '取引先'

    # 例: 画面に出ている文字をログに残す
    Get-UiTexts -Root $window | Select-Object -First 30 | ForEach-Object { Write-ProbeLog "  文字: $_" }
    [void](Request-AppCapture -ProbeDirectory $OutDir -Name '02-after')
    # ---------------------------------------------------------------------
}
catch {
    Write-ProbeLog "失敗: $($_.Exception.Message)"
    $exitCode = 1
    try { [void](Request-AppCapture -ProbeDirectory $OutDir -Name 'zz-failed' -TimeoutSec 10) } catch { }
}
finally {
    Stop-ProbeApp -Process $app
}

exit $exitCode
