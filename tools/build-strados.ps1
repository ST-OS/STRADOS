<#
.SYNOPSIS
Builds the STRADOS release binary for x86-64-v3 CPUs.

.DESCRIPTION
STRADOS is a performance fork of LarpCity. This script is the supported way to
produce its release executable, because the optimizations live in the build as
much as in the source:

  * `target-cpu=x86-64-v3` (AVX2/FMA/BMI2), set here rather than in
    `.cargo/config.toml` so a plain `cargo build` still runs on older CPUs.
  * `lto = "fat"` and `codegen-units = 1` from `Cargo.toml`'s release profile.
  * `LARP_BUILD` names the release, which the log banner and the window
    caption report (`--version` prints the CLI package version, `larp 0.1.0`).

The binary keeps the name `larp.exe` on purpose. LarpCity's install layout,
its `LARP_*` variables, the NVIDIA profile it writes, the packaged-folder
detection and mod loaders (Kerosene included) all key off that name, so a
rename would cost compatibility without making anything faster.

.PARAMETER Version
Release name compiled into the binary. Defaults to `v0.1.0`.
Use a name that starts with `v`, as the release flow does.

.PARAMETER Diagnostics
Also build the diagnostics binary (`larp-diag.exe`).

.PARAMETER OutDir
Where the executables are copied. Defaults to `<repo>\dist\STRADOS\bin`.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-strados.ps1

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-strados.ps1 -Version v0.1.1 -Diagnostics
#>
[CmdletBinding()]
param(
    [string]$Version = 'v0.1.0',
    [switch]$Diagnostics,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) {
    $OutDir = Join-Path $root 'dist\STRADOS\bin'
}

if ($Version -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') {
    throw "Version '$Version' has characters that do not belong in a build name."
}

# Locate the compiler the shader build script needs. A caller's DXC wins; then
# the newest Windows Kits copy; then dxc on PATH.
if (-not $env:DXC) {
    $kits = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter dxc.exe -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($kits) {
        $env:DXC = $kits.FullName
    } elseif (Get-Command dxc.exe -ErrorAction SilentlyContinue) {
        $env:DXC = (Get-Command dxc.exe).Source
    } else {
        throw 'dxc.exe not found. Set DXC to the DirectX Shader Compiler (Windows SDK or Vulkan SDK), or put it on PATH.'
    }
}
Write-Host "dxc: $env:DXC"
Write-Host "STRADOS build name: $Version"

# Find Cargo's output, honoring CARGO_TARGET_DIR / CARGO_BUILD_TARGET.
$targetRoot = Join-Path $root 'target'
if ($env:CARGO_TARGET_DIR) {
    $targetRoot = $env:CARGO_TARGET_DIR
    if (-not [System.IO.Path]::IsPathRooted($targetRoot)) {
        $targetRoot = Join-Path $root $targetRoot
    }
}
$releaseDir = Join-Path $targetRoot 'release'
if ($env:CARGO_BUILD_TARGET) {
    $releaseDir = Join-Path (Join-Path $targetRoot $env:CARGO_BUILD_TARGET) 'release'
}
$target = Join-Path $releaseDir 'larp.exe'

$previousRustflags = $env:RUSTFLAGS
$previousEncodedRustflags = $env:CARGO_ENCODED_RUSTFLAGS
$previousBuildName = $env:LARP_BUILD
$encodedSeparator = [string][char]0x1f

Push-Location $root
try {
    # Cargo prefers CARGO_ENCODED_RUSTFLAGS over RUSTFLAGS; put the baseline
    # where Cargo actually reads it and keep the caller's flags.
    $baseline = "-C${encodedSeparator}target-cpu=x86-64-v3"
    if (-not [string]::IsNullOrEmpty($previousEncodedRustflags)) {
        $env:CARGO_ENCODED_RUSTFLAGS = "$previousEncodedRustflags$encodedSeparator$baseline"
    } else {
        if ([string]::IsNullOrEmpty($previousRustflags)) {
            $env:RUSTFLAGS = '-C target-cpu=x86-64-v3'
        } else {
            $env:RUSTFLAGS = "$previousRustflags -C target-cpu=x86-64-v3"
        }
        Remove-Item Env:CARGO_ENCODED_RUSTFLAGS -ErrorAction SilentlyContinue
    }
    $env:LARP_BUILD = $Version

    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

    Write-Host 'Building larp.exe (release, Fat LTO, codegen-units=1, x86-64-v3)...'
    cargo build --locked --release -p larp
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Copy-Item -LiteralPath $target -Destination (Join-Path $OutDir 'larp.exe') -Force

    # The replacement shaders the build compiled from `shaders\replace\`.
    # They are matched to this executable; a package that keeps the previous
    # release's folder loses the two programs that changed or fails the
    # identity check.
    $shaderReplace = Join-Path $root 'target\shader-replace'
    if (Test-Path -LiteralPath $shaderReplace) {
        $outReplace = Join-Path $OutDir 'shader-replace'
        New-Item -ItemType Directory -Force -Path $outReplace | Out-Null
        Get-ChildItem -LiteralPath $shaderReplace |
            Copy-Item -Destination $outReplace -Recurse -Force
        Write-Host "Replacement shaders: $outReplace"
    } else {
        Write-Warning "target\shader-replace not found; the package needs a shader-replace folder beside larp.exe"
    }

    if ($Diagnostics) {
        Write-Host 'Building larp-diag.exe (release diagnostics, same flags)...'
        cargo build --locked --release -p larp --features diagnostics
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        Copy-Item -LiteralPath $target -Destination (Join-Path $OutDir 'larp-diag.exe') -Force
    }

    Write-Host ''
    Write-Host "Done. STRADOS $Version is in $OutDir"
    Get-ChildItem -LiteralPath $OutDir -Filter '*.exe' |
        ForEach-Object { '{0}  {1:N0} bytes  SHA256 {2}' -f $_.Name, $_.Length, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
}
finally {
    if ([string]::IsNullOrEmpty($previousEncodedRustflags)) {
        Remove-Item Env:CARGO_ENCODED_RUSTFLAGS -ErrorAction SilentlyContinue
    } else {
        $env:CARGO_ENCODED_RUSTFLAGS = $previousEncodedRustflags
    }
    if ([string]::IsNullOrEmpty($previousRustflags)) {
        Remove-Item Env:RUSTFLAGS -ErrorAction SilentlyContinue
    } else {
        $env:RUSTFLAGS = $previousRustflags
    }
    if ([string]::IsNullOrEmpty($previousBuildName)) {
        Remove-Item Env:LARP_BUILD -ErrorAction SilentlyContinue
    } else {
        $env:LARP_BUILD = $previousBuildName
    }
    Pop-Location
}
