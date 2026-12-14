<#
.SYNOPSIS
Runs the interleaved baseline/STRADOS benchmark matrix with
`tools\bench-session.ps1`, one warm-up each and `-Runs` measured pairs.

.DESCRIPTION
The sequence is chosen so that build and run order are not the same thing:

  - one discarded warm-up per build (warm cache, same route),
  - then `-Runs` pairs, alternating which build goes first.

Every session restores the same snapshot and uses the same route, settings,
cache and window. `bench-session.ps1` archives each log as
`logs\bench-<label>.log`; feed those files to `benchmark-report.ps1`.

A session that never reaches the world (the menu draws about 11 draws a
frame, so the route's presses were lost) is detected by `bench-session.ps1`
and run once more under the same label. An invalid log therefore does not
enter the dataset.

The display and system are kept awake for the duration with
`SetThreadExecutionState`, and released when the matrix ends.

.PARAMETER BaselineExe
The stock LarpCity larp.exe to test.

.PARAMETER CandidateExe
The STRADOS larp.exe to test.

.PARAMETER Install
The install to test in. Defaults to `E:\STRADOS`.

.PARAMETER Snapshot
Snapshot passed to every session. Defaults to the newest
`<install>\bench\snapshot-*` folder.

.PARAMETER Runs
Measured sessions per build. Defaults to 3.

.PARAMETER Seconds
Session length passed to `bench-session.ps1`. Defaults to 190.

.PARAMETER Cooldown
Seconds to idle between sessions. Defaults to 15.

.PARAMETER SkipWarmup
Go straight to the measured pairs.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\bench-matrix.ps1 `
  -BaselineExe D:\Games\STRADOS-baseline\baseline-larp.exe `
  -CandidateExe D:\Games\STRADOS\dist\STRADOS\bin\larp.exe
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BaselineExe,
    [Parameter(Mandatory = $true)]
    [string]$CandidateExe,
    [string]$Install = 'E:\STRADOS',
    [string]$Snapshot,
    [ValidateRange(1, 10)]
    [int]$Runs = 3,
    [int]$Seconds = 190,
    [int]$Cooldown = 15,
    [switch]$SkipWarmup
)

$ErrorActionPreference = 'Stop'
$session = Join-Path $PSScriptRoot 'bench-session.ps1'
$BaselineExe = (Resolve-Path -LiteralPath $BaselineExe).Path
$CandidateExe = (Resolve-Path -LiteralPath $CandidateExe).Path
$Install = (Resolve-Path -LiteralPath $Install).Path

if (-not $Snapshot) {
    $Snapshot = Get-ChildItem (Join-Path $Install 'bench') -Directory -Filter 'snapshot-*' -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Snapshot) { throw 'no snapshot: pass -Snapshot <folder>' }
$Snapshot = (Resolve-Path -LiteralPath $Snapshot).Path

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class KeepAwake {
    [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);
    public const uint Continuous = 0x80000000;
    public const uint SystemRequired = 0x00000001;
    public const uint DisplayRequired = 0x00000002;
}
"@
[void][KeepAwake]::SetThreadExecutionState([KeepAwake]::Continuous -bor [KeepAwake]::SystemRequired -bor [KeepAwake]::DisplayRequired)

function Invoke-Session {
    param([string]$Name, [string]$Exe)
    # Exit 2 means the log reached the end cleanly but never entered the world
    # (for example the title's startup ran slow and the fixed A presses landed
    # before the menu took input). That says nothing about the build, so the
    # session is run once more under the same label and route.
    $maxAttempts = 2
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $suffix = if ($attempt -eq 1) { '' } else { " (attempt $attempt)" }
        Write-Host ''
        Write-Host ("=== {0}{1} @ {2:HH:mm:ss} ===" -f $Name, $suffix, (Get-Date))
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $session,
            '-Exe', $Exe, '-Label', $Name, '-Install', $Install,
            '-Snapshot', $Snapshot, '-Seconds', $Seconds)
        # Out-Host keeps the child session's output on the console instead of in
        # this function's return value, so the caller gets the exit code alone.
        & powershell @arguments | Out-Host
        $code = $LASTEXITCODE
        $retry = ($code -eq 2 -and $attempt -lt $maxAttempts)
        if ($retry) {
            Write-Warning "session ${Name}: the log shows no gameplay; retrying once"
        } elseif ($code -ne 0) {
            Write-Warning "session ${Name}: exit $code"
        }
        if ($Cooldown -gt 0) {
            Write-Host "cooling down ${Cooldown}s"
            Start-Sleep -Seconds $Cooldown
        }
        if (-not $retry) { return $code }
    }
}

try {
    $failed = @()
    if (-not $SkipWarmup) {
        if ((Invoke-Session -Name 'warmup-baseline' -Exe $BaselineExe) -ne 0) { $failed += 'warmup-baseline' }
        if ((Invoke-Session -Name 'warmup-strados' -Exe $CandidateExe) -ne 0) { $failed += 'warmup-strados' }
    }
    for ($i = 1; $i -le $Runs; $i++) {
        $pair = if ($i % 2 -eq 1) {
            @(@("baseline-$i", $BaselineExe), @("strados-$i", $CandidateExe))
        } else {
            @(@("strados-$i", $CandidateExe), @("baseline-$i", $BaselineExe))
        }
        foreach ($run in $pair) {
            if ((Invoke-Session -Name $run[0] -Exe $run[1]) -ne 0) { $failed += $run[0] }
        }
    }
    Write-Host ''
    if ($failed.Count -eq 0) {
        Write-Host "matrix: $Runs pairs done, every session archived under $Install\logs"
    } else {
        Write-Warning "matrix: sessions not clean: $($failed -join ', ')"
        exit 1
    }
} finally {
    [void][KeepAwake]::SetThreadExecutionState([KeepAwake]::Continuous)
}
