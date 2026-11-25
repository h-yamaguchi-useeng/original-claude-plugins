<#
.SYNOPSIS
    画面に映らない別のデスクトップの中で PowerShell スクリプトを動かし、終わるまで待つ。

.DESCRIPTION
    Windows のデスクトップ（CreateDesktop）は窓を入れておく入れ物で、1 回のログインの中に複数作れる。
    画面に映り、マウスとキー入力が届くのは表示中の 1 つだけなので、ここで作ったデスクトップの中で
    アプリを起動・操作しても、使っている人の前面の窓・マウス・キー入力の先は変わらない。
    Win+Tab の仮想デスクトップとは別物（あちらは同じデスクトップの見た目を切り替えているだけ）。

    - 中で動かすスクリプト（ドライバ）が起動したアプリも、同じデスクトップに入る（子は親のデスクトップを受け継ぐ）
    - UI Automation は同じデスクトップの窓にしか届かないので、操作するスクリプトも必ずこの中で動かす
    - 中のプロセスはジョブにまとめ、終わったとき・時間切れのときにまとめて止める（アプリの閉じ忘れが残らない）
    - 表示を切り替える命令（SwitchDesktop）は使わない
    - 別のデスクトップは画面に合成されないので、OS 側の撮影（PrintWindow など）は真っ白になる。
      撮影はアプリ自身に描かせる（WPF なら RenderTargetBitmap）

.PARAMETER Script
    別のデスクトップの中で動かす PowerShell スクリプト（ドライバ）のパス

.PARAMETER Arguments
    ドライバに渡す引数（配列）。PowerShell の中から呼ぶときに使う: -Arguments @('-OutDir', 'C:\temp')

.PARAMETER ArgumentLine
    ドライバに渡す引数を、コマンドラインの文字列のまま渡す（-Arguments の後ろにそのまま付く）。
    pwsh -File や bash から呼ぶときに使う: -ArgumentLine '-OutDir "C:\temp\probe" -Steps "wait-loaded"'

.PARAMETER TimeoutSec
    上限の秒数。超えたら中のプロセスをすべて止め、終了コード 124 を返す

.PARAMETER LogPath
    ドライバのログの置き場所（既定は一時フォルダ）。ドライバには環境変数 HIDDEN_DESKTOP_LOG で渡す。
    終わったら中身を表示する

.EXAMPLE
    & .\Invoke-HiddenDesktop.ps1 -Script .\Probe-App.ps1 -Arguments @('-OutDir', 'C:\temp\probe')

.EXAMPLE
    pwsh -NoProfile -File Invoke-HiddenDesktop.ps1 -Script .\Probe-App.ps1 -ArgumentLine '-OutDir "C:\temp\probe"'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Script,
    [string[]]$Arguments = @(),
    [string]$ArgumentLine = '',
    [int]$TimeoutSec = 300,
    [string]$LogPath
)

$ErrorActionPreference = 'Stop'

$scriptPath = (Resolve-Path -LiteralPath $Script).Path
if (-not $LogPath) {
    $LogPath = Join-Path ([System.IO.Path]::GetTempPath()) ("hidden-desktop-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + ".log")
}
$LogPath = [System.IO.Path]::GetFullPath($LogPath)
New-Item -ItemType Directory -Force -Path (Split-Path $LogPath) | Out-Null
Set-Content -LiteralPath $LogPath -Value $null -Encoding utf8

if (-not ('HiddenDesktopRunner' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class HiddenDesktopRunner
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO
    {
        public int cb;
        public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

    [StructLayout(LayoutKind.Sequential)]
    struct JOBOBJECT_BASIC_LIMIT_INFORMATION
    {
        public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
        public uint LimitFlags;
        public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
        public uint ActiveProcessLimit;
        public UIntPtr Affinity;
        public uint PriorityClass, SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct IO_COUNTERS { public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount, ReadTransferCount, WriteTransferCount, OtherTransferCount; }

    [StructLayout(LayoutKind.Sequential)]
    struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION
    {
        public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
        public IO_COUNTERS IoInfo;
        public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }

    const uint GENERIC_ALL = 0x10000000;
    const uint CREATE_SUSPENDED = 0x00000004;
    const uint CREATE_NO_WINDOW = 0x08000000;
    const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x00002000;
    const int JobObjectExtendedLimitInformation = 9;
    const uint WAIT_TIMEOUT = 0x00000102;

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateDesktop(string lpszDesktop, IntPtr lpszDevice, IntPtr pDevmode, uint dwFlags, uint dwDesiredAccess, IntPtr lpsa);

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool CloseDesktop(IntPtr hDesktop);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcess(string lpApplicationName, StringBuilder lpCommandLine, IntPtr lpProcessAttributes, IntPtr lpThreadAttributes,
        bool bInheritHandles, uint dwCreationFlags, IntPtr lpEnvironment, string lpCurrentDirectory, ref STARTUPINFO lpStartupInfo, out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateJobObject(IntPtr lpJobAttributes, string lpName);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetInformationJobObject(IntPtr hJob, int infoClass, ref JOBOBJECT_EXTENDED_LIMIT_INFORMATION info, uint cbInfo);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool AssignProcessToJobObject(IntPtr hJob, IntPtr hProcess);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool TerminateJobObject(IntPtr hJob, uint exitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint ResumeThread(IntPtr hThread);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetExitCodeProcess(IntPtr hProcess, out uint exitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    /// <summary>
    /// 別のデスクトップを作り、その中でコマンドを動かして終わるまで待つ。時間切れなら 124 を返す
    /// </summary>
    public static int Run(string commandLine, string workingDirectory, int timeoutMs)
    {
        string name = "ClaudeHidden-" + Guid.NewGuid().ToString("N").Substring(0, 8);
        IntPtr desktop = CreateDesktop(name, IntPtr.Zero, IntPtr.Zero, 0, GENERIC_ALL, IntPtr.Zero);
        if (desktop == IntPtr.Zero) throw new InvalidOperationException("CreateDesktop に失敗しました: " + Marshal.GetLastWin32Error());

        IntPtr job = IntPtr.Zero;
        PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
        try
        {
            // 中のプロセスをまとめて止められるよう、ジョブに入れる（ジョブを閉じると中の全プロセスが止まる）
            job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) throw new InvalidOperationException("CreateJobObject に失敗しました: " + Marshal.GetLastWin32Error());
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = new JOBOBJECT_EXTENDED_LIMIT_INFORMATION();
            limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref limits, (uint)Marshal.SizeOf(typeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION))))
                throw new InvalidOperationException("SetInformationJobObject に失敗しました: " + Marshal.GetLastWin32Error());

            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            si.lpDesktop = "WinSta0\\" + name;
            if (!CreateProcess(null, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false,
                    CREATE_SUSPENDED | CREATE_NO_WINDOW, IntPtr.Zero, workingDirectory, ref si, out pi))
                throw new InvalidOperationException("CreateProcess に失敗しました: " + Marshal.GetLastWin32Error());

            if (!AssignProcessToJobObject(job, pi.hProcess))
                throw new InvalidOperationException("AssignProcessToJobObject に失敗しました: " + Marshal.GetLastWin32Error());
            ResumeThread(pi.hThread);

            if (WaitForSingleObject(pi.hProcess, (uint)timeoutMs) == WAIT_TIMEOUT)
            {
                TerminateJobObject(job, 124);
                return 124;
            }

            uint code;
            GetExitCodeProcess(pi.hProcess, out code);
            return (int)code;
        }
        finally
        {
            if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
            // ドライバが閉じ忘れたアプリも、ここでまとめて止まる
            if (job != IntPtr.Zero) CloseHandle(job);
            CloseDesktop(desktop);
        }
    }
}
'@
}

# Windows のコマンドライン規則で 1 つの引数を囲む（空白・日本語・引用符を含んでも 1 つの引数として渡る）
function ConvertTo-CommandLineArgument([string]$Value) {
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    $sb = [System.Text.StringBuilder]::new('"')
    $backslashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { $backslashes++; continue }
        if ($ch -eq '"') { [void]$sb.Append('\', $backslashes * 2 + 1); $backslashes = 0; [void]$sb.Append('"'); continue }
        if ($backslashes -gt 0) { [void]$sb.Append('\', $backslashes); $backslashes = 0 }
        [void]$sb.Append($ch)
    }
    if ($backslashes -gt 0) { [void]$sb.Append('\', $backslashes * 2) }
    [void]$sb.Append('"')
    $sb.ToString()
}

$shell = (Get-Command pwsh -ErrorAction SilentlyContinue)?.Source
if (-not $shell) { $shell = (Get-Command powershell).Source }

$parts = @($shell, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath) + $Arguments
$commandLine = ($parts | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join ' '
if ($ArgumentLine) { $commandLine += ' ' + $ArgumentLine }

# ドライバはこの環境変数のファイルにログを書く（UiProbe.psm1 の Write-ProbeLog）
$env:HIDDEN_DESKTOP_LOG = $LogPath
$started = Get-Date
$code = [HiddenDesktopRunner]::Run($commandLine, (Get-Location).Path, $TimeoutSec * 1000)
$elapsed = [int]((Get-Date) - $started).TotalSeconds

Get-Content -LiteralPath $LogPath -Encoding utf8 -ErrorAction SilentlyContinue
if ($code -eq 124) {
    Write-Output "[hidden-desktop] ${TimeoutSec} 秒で打ち切り、中のプロセスを止めました（ログ: $LogPath）"
} else {
    Write-Output "[hidden-desktop] 終了コード $code（${elapsed} 秒・ログ: $LogPath）"
}
exit $code
