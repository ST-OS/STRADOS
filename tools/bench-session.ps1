<#
.SYNOPSIS
One fully automated A/B session: restore the benchmark snapshot, run a chosen
larp.exe through a scripted pad route, close it after a fixed time, archive the
play log under a label.

.DESCRIPTION
`ab-run.ps1` drives the install's own launcher and needs a person at the
keyboard. This script removes the person:

  1. verifies the candidate executable is a larp build,
  2. backs up the install's current `bin\larp.exe` as `larp.previous.exe`
     (once; an earlier backup is not overwritten) and copies the candidate in,
  3. restores the saves, `settings.ini`, `menu_style.ini` and the package's
     `options.ini` from a snapshot, so every run starts from the same save,
     position and graphics settings (the title autosaves during a run),
  4. deletes `cache\safe-mode.marker` and the previous `logs\play.log`,
  5. starts `bin\larp.exe run` directly with the environment `bin\launch.ps1`
     would set, plus `LARP_INPUT_SCRIPT` pointing at the route,
  6. waits `-Seconds`, asks the title's window to close (`WM_CLOSE`, the same
     as closing it), and falls back to ending the process tree,
  7. archives `logs\play.log` as `logs\bench-<label>.log` and writes
     `logs\bench-<label>.json` with the exe hash, route hash and timings.

Run it alternately for the baseline and the candidate, then feed the archived
logs to `benchmark-report.ps1`. The scripted route is `tools\bench-route.txt`.

.PARAMETER Exe
The larp.exe to test.

.PARAMETER Label
Name for this session, e.g. `baseline-1` or `strados-1`; archived as
`logs\bench-<label>.log`.

.PARAMETER Install
The install to test in. Defaults to `E:\STRADOS`.

.PARAMETER Route
The `LARP_INPUT_SCRIPT` route. Defaults to `tools\bench-route.txt` beside this
script.

.PARAMETER Snapshot
The folder `restore` copies `saves`, `settings.ini` and `menu_style.ini` from,
and whose `options.ini` goes to the package root. Defaults to the newest
`<install>\bench\snapshot-*` folder.

.PARAMETER Seconds
How long the game runs, counted from process start. The default route ends at
i160 s and the world is in by i50 s; 190 s leaves the last window whole.

.PARAMETER SeriesX
Launch as an Xbox Series X instead of Series S.

.PARAMETER NoRestore
Leave the install's saves and settings alone (a quick probe, not a comparable
run).

.PARAMETER KeepInstallExe
Do not copy the candidate over `bin\larp.exe` (run whatever is installed).

.PARAMETER MinGameplay
The archived log must hold at least this many windows with 5000 draws a frame,
or the session counts as invalid (exit 2) and the matrix retries it once. A
menu window draws about 11; a gameplay window in the scripted route draws
thousands. Pass 0 for a short probe that is not meant to reach the world.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\bench-session.ps1 `
  -Exe D:\Games\STRADOS-baseline\baseline-larp.exe -Label baseline-1

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\bench-session.ps1 `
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
    [string]$Route,
    [string]$Snapshot,
    [int]$Seconds = 190,
    [switch]$SeriesX,
    [switch]$NoRestore,
    [switch]$KeepInstallExe,
    [int]$MinGameplay = 10
)

$ErrorActionPreference = 'Stop'

if ($Seconds -lt 30) { throw "-Seconds $Seconds is too short to reach the world" }

$Exe = (Resolve-Path -LiteralPath $Exe).Path
$Install = (Resolve-Path -LiteralPath $Install).Path
$bin = Join-Path $Install 'bin'
$target = Join-Path $bin 'larp.exe'
$logs = Join-Path $Install 'logs'
$cache = Join-Path $Install 'cache'
$dataRoot = Join-Path $Install 'data'
$options = Join-Path $Install 'options.ini'
$play = Join-Path $logs 'play.log'

if (-not $Route) { $Route = Join-Path $PSScriptRoot 'bench-route.txt' }
$Route = (Resolve-Path -LiteralPath $Route).Path

foreach ($required in @($target, $options)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "not a complete STRADOS/Larp install: missing $required"
    }
}
$gameDir = (Get-Content (Join-Path $Install 'game-dir.txt') -TotalCount 1).Trim()
$title = Join-Path $gameDir 'game_scarlett_master.exe'
if (-not (Test-Path -LiteralPath $title)) { throw "no game at ${title}: run configure.cmd again" }

$running = @(Get-Process larp, game_scarlett_master -ErrorAction SilentlyContinue)
if ($running.Count -ne 0) {
    throw "a session is already running: $($running | ForEach-Object { "$($_.ProcessName) $($_.Id)" } | Out-String)"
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

New-Item -ItemType Directory -Force -Path $logs, $cache | Out-Null

if (-not $KeepInstallExe) {
    $backup = Join-Path $bin 'larp.previous.exe'
    if (-not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $target -Destination $backup
    }
    Copy-Item -LiteralPath $Exe -Destination $target -Force
}
$exeHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
$routeHash = (Get-FileHash -LiteralPath $Route -Algorithm SHA256).Hash

if (-not $NoRestore) {
    if (-not $Snapshot) {
        $Snapshot = Get-ChildItem (Join-Path $Install 'bench') -Directory -Filter 'snapshot-*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $Snapshot) {
        throw 'no snapshot: pass -Snapshot <folder> or use -NoRestore for a probe'
    }
    $Snapshot = (Resolve-Path -LiteralPath $Snapshot).Path
    if (-not (Test-Path -LiteralPath (Join-Path $Snapshot 'saves'))) {
        throw "$Snapshot has no saves folder"
    }
    $data = Get-ChildItem $dataRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'settings.ini') } |
        Select-Object -First 1
    if (-not $data) { throw "no title data folder with settings.ini under $dataRoot" }
    if (Test-Path -LiteralPath (Join-Path $data.FullName 'saves')) {
        Remove-Item -LiteralPath (Join-Path $data.FullName 'saves') -Recurse -Force
    }
    Copy-Item -LiteralPath (Join-Path $Snapshot 'saves') -Destination (Join-Path $data.FullName 'saves') -Recurse
    Copy-Item -LiteralPath (Join-Path $Snapshot 'settings.ini') -Destination (Join-Path $data.FullName 'settings.ini') -Force
    $style = Join-Path $Snapshot 'menu_style.ini'
    if (Test-Path -LiteralPath $style) {
        Copy-Item -LiteralPath $style -Destination (Join-Path $data.FullName 'menu_style.ini') -Force
    }
    Copy-Item -LiteralPath (Join-Path $Snapshot 'options.ini') -Destination $options -Force
    Write-Host "restored: $Snapshot"
}

Remove-Item -LiteralPath (Join-Path $cache 'safe-mode.marker') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $play -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$play.err" -Force -ErrorAction SilentlyContinue

# The environment bin\launch.ps1 sets, with the scripted route and the Series S
# console series-s.cmd asks for.
Get-ChildItem env:LARP_* | ForEach-Object { Remove-Item "env:$($_.Name)" }
$env:LARP_CACHE_DIR = $cache
$env:LARP_DATA_DIR = $dataRoot
$env:LARP_FRAME_RATE = '60'
$env:LARP_DLSS_PATH = Join-Path $bin 'dlss'
$env:LARP_FSR_PATH = Join-Path $bin 'fsr'
$env:LARP_DS_TRIGGERS = '1'
$env:LARP_PROMPTS = 'auto'
$env:LARP_TRAINER = '1'
$env:LARP_INPUT_SCRIPT = $Route

$arguments = @('run', "`"$title`"", '--execute')
if (-not $SeriesX) { $arguments += @('--console', 'series-s') }
$arguments += '--'
$arguments += '-skipToIIS'

Write-Host "install:  $Install"
Write-Host "running:  $Exe"
Write-Host "installed as: $target ($exeHash)"
Write-Host "label:    $Label"
Write-Host "route:    $Route"
Write-Host "seconds:  $Seconds"

# The title stops taking pad input while its window is not the foreground one.
# A session started from a background shell does not always get the foreground
# by itself, and then every route press is ignored: the log stays on the menu.
# Find the window by process and title, focus it before the route starts, and
# take it back if something else steals it.
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class BenchWin {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);

    public static IntPtr Find(uint pid, string titlePart) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h)) return true;
            uint p;
            GetWindowThreadProcessId(h, out p);
            if (p != pid) return true;
            var text = new StringBuilder(256);
            GetWindowText(h, text, 256);
            if (text.ToString().IndexOf(titlePart, StringComparison.OrdinalIgnoreCase) >= 0) {
                found = h;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static void Focus(IntPtr h) {
        uint pid;
        uint foreground = GetWindowThreadProcessId(GetForegroundWindow(), out pid);
        uint self = GetCurrentThreadId();
        AttachThreadInput(self, foreground, true);
        ShowWindow(h, 9);
        SetWindowPos(h, IntPtr.Zero, 0, 0, 0, 0, 0x0003);
        BringWindowToTop(h);
        SetForegroundWindow(h);
        AttachThreadInput(self, foreground, false);
    }
}
"@

$started = Get-Date
$p = Start-Process -FilePath $target -ArgumentList $arguments -WorkingDirectory $Install `
    -NoNewWindow -PassThru -RedirectStandardOutput $play -RedirectStandardError "$play.err"
$null = $p.Handle

function Wait-ForGameExit {
    param([System.Diagnostics.Process]$Process, [int]$Milliseconds)
    $until = (Get-Date).AddMilliseconds($Milliseconds)
    while (-not $Process.HasExited -and (Get-Date) -lt $until) {
        Start-Sleep -Milliseconds 250
    }
}

$hwnd = [IntPtr]::Zero
$focusLogged = $false
$nextFocus = 2
while (-not $p.HasExited) {
    $elapsed = ((Get-Date) - $started).TotalSeconds
    if ($elapsed -ge $Seconds) { break }
    Start-Sleep -Milliseconds 200
    if ($elapsed -lt $nextFocus) { continue }
    if ($hwnd -eq [IntPtr]::Zero -or -not [BenchWin]::IsWindow($hwnd)) {
        $hwnd = [BenchWin]::Find([uint32]$p.Id, 'Americas')
    }
    if ($hwnd -ne [IntPtr]::Zero -and [BenchWin]::GetForegroundWindow() -ne $hwnd) {
        [BenchWin]::Focus($hwnd)
        if (-not $focusLogged) {
            Write-Host "focused window $hwnd (foreground $([BenchWin]::GetForegroundWindow()))"
            $focusLogged = $true
        }
    }
    # The menu presses are 300 ms pulses, so a background window must not miss
    # them: check once a second, not once every five.
    $nextFocus = $elapsed + 1
}

$reached = -not $p.HasExited
if ($reached) {
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][BenchWin]::PostMessage($hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
        Write-Host "posted WM_CLOSE to $hwnd"
    } else {
        $p.Refresh()
        if ($p.MainWindowHandle -ne 0) {
            [void][BenchWin]::PostMessage($p.MainWindowHandle, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
            Write-Host "posted WM_CLOSE to $($p.MainWindowHandle)"
        } else {
            [void]$p.CloseMainWindow()
            Write-Host 'no main window handle; asked the process to close'
        }
    }
    Wait-ForGameExit -Process $p -Milliseconds 30000
}
$clean = $p.HasExited
if (-not $clean) {
    Write-Host 'still running 30 s after WM_CLOSE; ending the process tree'
    & taskkill /PID $p.Id /T /F | Out-Null
    Wait-ForGameExit -Process $p -Milliseconds 5000
    $clean = $p.HasExited
}
$elapsed = (Get-Date) - $started

# stderr comes from the D3D12 runtime, not from us; append it when the log file
# is no longer held, and leave it beside the log if it never frees up.
$appended = $false
$err = "$play.err"
if (Test-Path -LiteralPath $err) {
    for ($i = 0; $i -lt 40 -and -not $appended; $i++) {
        try {
            [System.IO.File]::AppendAllText($play, [System.IO.File]::ReadAllText($err))
            $appended = $true
        } catch {
            Start-Sleep -Milliseconds 250
        }
    }
    if ($appended) { Remove-Item -LiteralPath $err -ErrorAction SilentlyContinue }
    else { Write-Warning "stderr left at $err" }
}
# An unclean end makes the layer start in safe mode next time; the next session
# must not inherit that.
if (-not $clean) {
    Remove-Item -LiteralPath (Join-Path $cache 'safe-mode.marker') -Force -ErrorAction SilentlyContinue
}

$archive = Join-Path $logs "bench-$Label.log"
$meta = Join-Path $logs "bench-$Label.json"
$archived = Test-Path -LiteralPath $play
$gameplay = 0
if ($archived) {
    Copy-Item -LiteralPath $play -Destination $archive -Force
    # Count the windows that are in the world, not the title or a menu. This is
    # the guard against a run whose scripted presses landed before the menu
    # took input: it exits 0 and logs 60 fps, but every window draws about 11.
    $ansi = [regex]'\x1b\[[0-9;]*[A-Za-z]'
    $text = $ansi.Replace([System.IO.File]::ReadAllText($archive), '')
    foreach ($line in ($text -split "`r?`n")) {
        $m = [regex]::Match($line, '(?<draws>\d+) draws/frame')
        if ($m.Success -and [int]$m.Groups['draws'].Value -ge 5000) { $gameplay++ }
    }
    $metaData = [ordered]@{
        label      = $Label
        exe        = $exeHash
        route      = $routeHash
        snapshot   = $(if ($NoRestore) { $null } else { $Snapshot })
        started    = $started.ToString('o')
        elapsed_s  = [math]::Round($elapsed.TotalSeconds, 1)
        requested_s = $Seconds
        clean_exit = $clean
        gameplay_windows = $gameplay
        log        = $archive
    }
    $metaData | ConvertTo-Json | Set-Content -LiteralPath $meta -Encoding UTF8
    Write-Host "archived: $archive ($gameplay gameplay windows)"
} else {
    Write-Warning "the session wrote no play.log; exit unclean=$(-not $clean) after $($elapsed.ToString('hh\:mm\:ss'))"
}

$exit = if ($p.HasExited) { $p.ExitCode } else { $null }
Write-Host ("session: {0:hh\:mm\:ss}, clean {1}, exit {2}" -f $elapsed, $clean, $exit)
if (-not $clean) { exit 1 }
if (-not $archived) { exit 2 }
if ($gameplay -lt $MinGameplay) {
    Write-Warning "only $gameplay gameplay windows (need $MinGameplay): the route did not reach the world or the session was too short; this log is not comparable"
    exit 2
}
exit 0
