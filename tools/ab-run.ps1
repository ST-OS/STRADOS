<#
.SYNOPSIS
Runs one benchmark session of a chosen larp.exe in an install and archives the
play log under a label.

.DESCRIPTION
The A/B protocol needs identical install, settings, cache and launch path for
both builds; only larp.exe changes. This script does that:

  1. verifies the candidate executable is a larp build,
  2. backs up the install's current `bin\larp.exe` (as `larp.previous.exe`,
     once; an earlier backup is not overwritten),
  3. copies the candidate in,
  4. starts the install's own `bin\launch.ps1` (the same path series-s.cmd
     uses) and waits for the game to exit,
  5. renames `logs\play.log` to `logs\play-<label>.log`.

Run it alternately for the baseline and the candidate, then feed the archived
logs to `benchmark-report.ps1`.

.PARAMETER Exe
The larp.exe to test.

.PARAMETER Label
Name for this session's archived log, e.g. `baseline-1` or `strados-1`.

.PARAMETER Install
The install to test in. Defaults to `E:\STRADOS`.

.PARAMETER SeriesX
Launch as an Xbox Series X instead of Series S.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\ab-run.ps1 `
  -Exe D:\Games\STRADOS-baseline\baseline-larp.exe -Label baseline-1

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\ab-run.ps1 `
  -Exe D:\Games\STRADOS\dist\STRADOS\bin\larp.exe -Label strados-1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Exe,
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9._-]+$')]
    [string]$Label,
    [string]$Install = 'E:\STRADOS',
    [switch]$SeriesX
)

$ErrorActionPreference = 'Stop'

$Exe = (Resolve-Path -LiteralPath $Exe).Path
$Install = (Resolve-Path -LiteralPath $Install).Path
$bin = Join-Path $Install 'bin'
$target = Join-Path $bin 'larp.exe'
$launch = Join-Path $bin 'launch.ps1'
$logs = Join-Path $Install 'logs'

foreach ($required in @($target, $launch)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "not a complete STRADOS/Larp install: missing $required"
    }
}

# A build the loader cannot start fails here, not 30 seconds into a session.
# The exe prints a D3D12 runtime note to stderr; don't let $ErrorActionPreference='Stop' treat it as fatal.
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$version = & $Exe --version 2>&1 | Out-String
$versionExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap
if ($versionExit -ne 0) {
    throw "$Exe does not run: $version"
}

New-Item -ItemType Directory -Force -Path $logs | Out-Null
$backup = Join-Path $bin 'larp.previous.exe'
if (-not (Test-Path -LiteralPath $backup)) {
    Copy-Item -LiteralPath $target -Destination $backup
}

Copy-Item -LiteralPath $Exe -Destination $target -Force
Write-Host "install: $Install"
Write-Host "running: $Exe"
Write-Host "label:   $Label"
Write-Host ''

$arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $launch)
if (-not $SeriesX) { $arguments += '-SeriesS' }
$started = Get-Date
& powershell @arguments
$exit = $LASTEXITCODE
$elapsed = (Get-Date) - $started

$play = Join-Path $logs 'play.log'
$archive = Join-Path $logs "play-$Label.log"
if (Test-Path -LiteralPath $play) {
    Copy-Item -LiteralPath $play -Destination $archive -Force
    $banner = (Get-Content -LiteralPath $play -TotalCount 12 | Select-String -Pattern 'build' | Select-Object -First 1)
    Write-Host ''
    Write-Host "archived: $archive"
    if ($banner) { Write-Host "build line: $($banner.Line)" }
} else {
    Write-Warning "the launch wrote no play.log; exit $exit after $($elapsed.ToString('hh\:mm\:ss'))"
}

Write-Host ("session: {0:hh\:mm\:ss}, exit {1}" -f $elapsed, $exit)
exit $exit
