<#
.SYNOPSIS
Summarizes the frame-time lines LarpCity/STRADOS write to a play log, and
compares two runs.

.DESCRIPTION
The layer writes one line every ~5 seconds:

    24.4 fps, 40.9 ms/frame (...), 7952 draws/frame; ... the card about 93% busy
    times between presents over 125 frames: shortest 28.6 ms, median 38.9, 95th percentile 53.2, 99th 81.2, longest 89.0

This script turns those into a small, comparable summary. It is deliberately
crude and transparent: same route, same settings, same warm cache, and the
log lines are the measurement. Use `-SkipFirst` to drop loading screens.

.PARAMETER Log
One or more play logs to summarize.

.PARAMETER Baseline
A play log to compare every `-Log` against.

.PARAMETER SkipFirst
Drop this many leading windows (default 2, for the first frames after load).

.PARAMETER MinDraws
Drop windows below this many draws a frame. The menu draws about 11; a
scripted gameplay route draws thousands, so `-MinDraws 1000` keeps gameplay.

.PARAMETER Csv
Write the per-window table to this CSV path as well.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\benchmark-report.ps1 -Log E:\Larp\logs\play.log

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\benchmark-report.ps1 -Baseline baseline.log -Log strados.log

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\benchmark-report.ps1 `
  -Baseline E:\STRADOS\logs\bench-baseline-1.log `
  -Log E:\STRADOS\logs\bench-strados-1.log -MinDraws 1000
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Log,
    [string]$Baseline,
    [int]$SkipFirst = 2,
    [int]$MinDraws = 0,
    [string]$Csv
)

$ErrorActionPreference = 'Stop'

# The log is written with ANSI color codes; strip them before matching.
$ansi = [regex]'\x1b\[[0-9;]*[A-Za-z]'

function Read-Windows([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "log not found: $path"
    }
    $text = Get-Content -LiteralPath $path -Raw
    $text = $ansi.Replace($text, '')

    $windows = New-Object System.Collections.Generic.List[object]
    $last = $null
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '(?<fps>\d+(?:\.\d+)?) fps,\s*(?<ms>\d+(?:\.\d+)?) ms/frame \((?<cpu>\d+(?:\.\d+)?) ms preparing.*?(?<draws>\d+) draws/frame.*?the card about (?<busy>\d+)% busy') {
            if ($null -ne $last) { $windows.Add($last) }
            $last = [pscustomobject]@{
                Fps    = [double]$Matches.fps
                Ms     = [double]$Matches.ms
                Cpu    = [double]$Matches.cpu
                Draws  = [int]$Matches.draws
                Busy   = [int]$Matches.busy
                Median = $null
                P95    = $null
                P99    = $null
            }
            continue
        }
        if ($null -ne $last -and $line -match 'times between presents over \d+ frames: shortest \d+(?:\.\d+)? ms, median (?<med>\d+(?:\.\d+)?), 95th percentile (?<p95>\d+(?:\.\d+)?), 99th (?<p99>\d+(?:\.\d+)?)') {
            $last.Median = [double]$Matches.med
            $last.P95 = [double]$Matches.p95
            $last.P99 = [double]$Matches.p99
        }
    }
    if ($null -ne $last) { $windows.Add($last) }
    return $windows
}

function Measure-Median([double[]]$values) {
    if (-not $values -or $values.Count -eq 0) { return $null }
    $sorted = @($values | Sort-Object)
    $mid = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2 -eq 1) { return $sorted[$mid] }
    return ($sorted[$mid - 1] + $sorted[$mid]) / 2
}

function Measure-Percentile([double[]]$values, [double]$p) {
    if (-not $values -or $values.Count -eq 0) { return $null }
    $sorted = @($values | Sort-Object)
    $index = [int][math]::Ceiling($p / 100 * $sorted.Count) - 1
    return $sorted[[math]::Max(0, [math]::Min($index, $sorted.Count - 1))]
}

function Get-Summary([string]$path) {
    $all = Read-Windows $path
    $windows = @($all | Select-Object -Skip $SkipFirst | Where-Object { $_.Draws -ge $MinDraws })
    if ($windows.Count -eq 0) {
        throw "no frame-time windows left in $path (draws below $MinDraws?)"
    }
    $fps = [double[]]@($windows | ForEach-Object { $_.Fps })
    $ms = [double[]]@($windows | ForEach-Object { $_.Ms })
    $cpu = [double[]]@($windows | ForEach-Object { $_.Cpu })
    $p95 = [double[]]@($windows | Where-Object { $null -ne $_.P95 } | ForEach-Object { $_.P95 })
    $p99 = [double[]]@($windows | Where-Object { $null -ne $_.P99 } | ForEach-Object { $_.P99 })
    [pscustomobject]@{
        Log          = $path
        Windows      = $windows.Count
        MedianFps    = [math]::Round((Measure-Median $fps), 2)
        MeanFps      = [math]::Round(($fps | Measure-Object -Average).Average, 2)
        LowFps       = [math]::Round((Measure-Percentile $fps 10), 2)
        MinFps       = [math]::Round(($fps | Measure-Object -Minimum).Minimum, 2)
        MedianMs     = [math]::Round((Measure-Median $ms), 2)
        MedianCpuMs  = [math]::Round((Measure-Median $cpu), 2)
        MedianP95Ms  = [math]::Round((Measure-Median $p95), 2)
        MedianP99Ms  = [math]::Round((Measure-Median $p99), 2)
        MedianDraws  = [math]::Round((Measure-Median ([double[]]@($windows | ForEach-Object { $_.Draws }))), 0)
        MedianBusy   = [math]::Round((Measure-Median ([double[]]@($windows | ForEach-Object { $_.Busy }))), 0)
    }
}

$summaries = @()
foreach ($path in $Log) {
    $summaries += Get-Summary $path
}

Write-Host ''
$summaries | Format-Table -AutoSize Log, Windows, MedianFps, MeanFps, LowFps, MinFps, MedianMs, MedianCpuMs, MedianP95Ms, MedianP99Ms, MedianDraws, MedianBusy

if ($Baseline) {
    $base = Get-Summary $Baseline
    Write-Host ''
    Write-Host ("Baseline: {0} (median {1} fps, {2} ms)" -f $base.Log, $base.MedianFps, $base.MedianMs)
    foreach ($s in $summaries) {
        $fpsDelta = if ($base.MedianFps -gt 0) { ($s.MedianFps - $base.MedianFps) / $base.MedianFps * 100 } else { 0 }
        $msDelta = if ($base.MedianMs -gt 0) { ($s.MedianMs - $base.MedianMs) / $base.MedianMs * 100 } else { 0 }
        $cpuDelta = if ($base.MedianCpuMs -gt 0) { ($s.MedianCpuMs - $base.MedianCpuMs) / $base.MedianCpuMs * 100 } else { 0 }
        Write-Host ("{0}: {1:+0.0;-0.0;0.0}% median FPS, {2:+0.0;-0.0;0.0}% median frame time, {3:+0.0;-0.0;0.0}% median prepare" -f $s.Log, $fpsDelta, $msDelta, $cpuDelta)
    }
}

if ($Csv) {
    # One row per summarized log, so a spreadsheet can hold a matrix of runs.
    $summaries | Export-Csv -LiteralPath $Csv -NoTypeInformation -Encoding UTF8
    Write-Host ''
    Write-Host "Wrote $Csv"
}
