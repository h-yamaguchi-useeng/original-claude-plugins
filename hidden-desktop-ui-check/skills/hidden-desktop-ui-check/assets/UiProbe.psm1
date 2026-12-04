<#
    別のデスクトップの中で動かすスクリプト（ドライバ）から使う、画面操作の部品。
    Invoke-HiddenDesktop.ps1 で起動したドライバの中で Import-Module して使う。

    - 操作は UI Automation で行う（Invoke・SelectionItem・Value の各パターン）。
      マウス・キー入力（SendInput・SendKeys・SetCursorPos）は使わない。
      別のデスクトップの中から送っても、使っている人の画面に届くおそれがあるため
    - 撮影は Request-AppCapture でアプリ自身に描かせる（別のデスクトップは画面に合成されず、
      OS 側の撮影は真っ白になるため）。アプリ側に「撮影の口」が要る（references/wpf-capture-hook.md）
#>

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$script:A = [System.Windows.Automation.AutomationElement]
$script:Scope = [System.Windows.Automation.TreeScope]

function Write-ProbeLog {
    <# ログに 1 行書く（Invoke-HiddenDesktop.ps1 が終わったあとに表示する） #>
    param([Parameter(Mandatory)][string]$Message)
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $Message
    if ($env:HIDDEN_DESKTOP_LOG) { Add-Content -LiteralPath $env:HIDDEN_DESKTOP_LOG -Value $line -Encoding utf8 }
    else { Write-Output $line }
}

function Start-ProbeApp {
    <#
        アプリを起動し、何かの窓が出るまで待つ。戻り値は Process。
        出た窓が IME の小さな窓のこともある（B10）＝操作する窓は Get-ProbeWindow で探す
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [string[]]$Arguments = @(),
        [string]$WorkingDirectory = (Split-Path $Path),
        [int]$TimeoutSec = 60
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new($Path)
    foreach ($a in $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory = $WorkingDirectory
    # シェル経由にしない（親＝このドライバと同じ、別のデスクトップの中で起動させる）
    $psi.UseShellExecute = $false
    $process = [System.Diagnostics.Process]::Start($psi)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $process.Refresh()
        if ($process.HasExited) { throw "アプリが起動直後に終了しました（終了コード $($process.ExitCode)）" }
        if ($process.MainWindowHandle -ne 0) { return $process }
        Start-Sleep -Milliseconds 200
    }
    throw "${TimeoutSec} 秒たってもウィンドウが出ませんでした"
}

function Get-ProbeWindow {
    <#
        プロセスのアプリの窓の AutomationElement。出るまで待つ。
        MainWindowHandle は使わない＝アプリの窓ではなく IME の小さな窓（class=UAC_InputIndicatorOverlayWnd）を指すことがある（落とし穴 B10）。
        プロセスの最上位の窓から IME の窓を除き、-Title があれば名前が一致する窓を、無ければいちばん大きい窓を返す
    #>
    param(
        [Parameter(Mandatory)][System.Diagnostics.Process]$Process,
        [string]$Title,
        [int]$TimeoutSec = 30
    )
    $byProcess = [System.Windows.Automation.PropertyCondition]::new($script:A::ProcessIdProperty, $Process.Id)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        $windows = @($script:A::RootElement.FindAll($script:Scope::Children, $byProcess) | Where-Object {
            $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Window' -and
            $_.Current.ClassName -notmatch '^UAC[ _]Input' -and
            (-not $Title -or $_.Current.Name -eq $Title)
        })
        if ($windows.Count -gt 0) {
            return $windows | Sort-Object -Descending {
                $r = $_.Current.BoundingRectangle
                if ($r.IsEmpty) { 0 } else { $r.Width * $r.Height }
            } | Select-Object -First 1
        }
        Start-Sleep -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    throw "${TimeoutSec} 秒たってもアプリの窓が見つかりませんでした（Title=$Title）"
}

function Find-UiElement {
    <#
        名前（AutomationProperties.Name・ボタンやテキストの文字）で要素を探す。
        -Contains で部分一致、-ControlType で種類（Button・RadioButton・Text など）を絞る
    #>
    param(
        [Parameter(Mandatory)]$Root,
        [Parameter(Mandatory)][string]$Name,
        [switch]$Contains,
        [string]$ControlType,
        [int]$TimeoutSec = 10,
        [switch]$All
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        $found = @($Root.FindAll($script:Scope::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Where-Object {
            $n = $_.Current.Name
            ($Contains ? ($n -and $n.Contains($Name)) : ($n -eq $Name)) -and
            (-not $ControlType -or $_.Current.ControlType.ProgrammaticName -eq "ControlType.$ControlType")
        })
        if ($found.Count -gt 0) { return ($All ? $found : $found[0]) }
        Start-Sleep -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    throw "見つかりません: $Name"
}

function Get-PatternOwner {
    <#
        要素が操作の口（パターン）を持たなければ、親をたどって持っている要素を返す。
        ボタンの中の文字（Text）で見つけたときに、ボタン本体を押すため
    #>
    param([Parameter(Mandatory)]$Element, [Parameter(Mandatory)]$Pattern, [int]$MaxDepth = 4)
    $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
    $current = $Element
    for ($i = 0; $i -le $MaxDepth -and $current; $i++) {
        $p = $null
        if ($current.TryGetCurrentPattern($Pattern, [ref]$p)) { return $current, $p }
        $current = $walker.GetParent($current)
    }
    throw "操作できる要素が見つかりません: $($Element.Current.Name)"
}

function Invoke-UiButton {
    <# ボタンを押す（InvokePattern。マウスは使わない） #>
    param([Parameter(Mandatory)]$Root, [Parameter(Mandatory)][string]$Name, [switch]$Contains, [int]$TimeoutSec = 10)
    $el = Find-UiElement -Root $Root -Name $Name -Contains:$Contains -TimeoutSec $TimeoutSec
    $owner, $pattern = Get-PatternOwner -Element $el -Pattern ([System.Windows.Automation.InvokePattern]::Pattern)
    $pattern.Invoke()
    Write-ProbeLog "押した: $($owner.Current.Name)"
}

function Select-UiItem {
    <# ラジオボタン・タブ・一覧の項目を選ぶ（SelectionItemPattern） #>
    param([Parameter(Mandatory)]$Root, [Parameter(Mandatory)][string]$Name, [switch]$Contains, [int]$TimeoutSec = 10)
    $el = Find-UiElement -Root $Root -Name $Name -Contains:$Contains -TimeoutSec $TimeoutSec
    $owner, $pattern = Get-PatternOwner -Element $el -Pattern ([System.Windows.Automation.SelectionItemPattern]::Pattern)
    $pattern.Select()
    Write-ProbeLog "選んだ: $($owner.Current.Name)"
}

function Set-UiValue {
    <# 入力欄に値を入れる（ValuePattern。キー入力は送らない） #>
    param([Parameter(Mandatory)]$Element, [Parameter(Mandatory)][AllowEmptyString()][string]$Value)
    $Element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($Value)
}

function Get-UiTexts {
    <# 画面に出ている文字（Text 要素の名前）を上から順に返す #>
    param([Parameter(Mandatory)]$Root)
    $cond = [System.Windows.Automation.PropertyCondition]::new($script:A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Text)
    @($Root.FindAll($script:Scope::Descendants, $cond) | ForEach-Object { $_.Current.Name } | Where-Object { $_ })
}

function Wait-UiCondition {
    <# 条件（スクリプトブロック）が真になるまで待つ。時間切れは例外 #>
    param([Parameter(Mandatory)][scriptblock]$Condition, [int]$TimeoutSec = 30, [string]$Description = '条件')
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (& $Condition) { return }
        Start-Sleep -Milliseconds 300
    }
    throw "${TimeoutSec} 秒たっても ${Description} になりませんでした"
}

function Request-AppCapture {
    <#
        アプリ自身に画面を描かせて PNG を受け取る。
        ProbeDirectory に <Name>.capture を置くと、アプリが <Name>.png を書く約束（references/wpf-capture-hook.md）
    #>
    param([Parameter(Mandatory)][string]$ProbeDirectory, [Parameter(Mandatory)][string]$Name, [int]$TimeoutSec = 30)
    $png = Join-Path $ProbeDirectory "$Name.png"
    Remove-Item -LiteralPath $png -ErrorAction SilentlyContinue
    Set-Content -LiteralPath (Join-Path $ProbeDirectory "$Name.capture") -Value '' -Encoding utf8
    Wait-UiCondition -TimeoutSec $TimeoutSec -Description "撮影（$Name.png）" -Condition { Test-Path -LiteralPath $png }
    Write-ProbeLog "撮影: $png"
    $png
}

function Stop-ProbeApp {
    <# アプリを閉じる。閉じなければ止める（ジョブを閉じたときにも止まる） #>
    param([Parameter(Mandatory)][System.Diagnostics.Process]$Process, [switch]$Kill)
    if ($Process.HasExited) { return }
    if (-not $Kill) {
        [void]$Process.CloseMainWindow()
        if ($Process.WaitForExit(10000)) { return }
    }
    $Process.Kill($true)
}

Export-ModuleMember -Function Write-ProbeLog, Start-ProbeApp, Get-ProbeWindow, Find-UiElement, Invoke-UiButton,
    Select-UiItem, Set-UiValue, Get-UiTexts, Wait-UiCondition, Request-AppCapture, Stop-ProbeApp
