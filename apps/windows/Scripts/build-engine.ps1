# Builds the NetScanner engine (ns.exe) that the app bundles.
#
# The engine is this repository's own, from the same commit as the app,
# so there is no version to pin and nothing to download. MSBuild runs
# this before every build; Zig caches what did not change.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File Scripts/build-engine.ps1
#
# Output:
#   NetScannerDesktop/Assets/Tools/ns.exe (gitignored, copied to build output)

$ErrorActionPreference = "Stop"
$appRoot = Split-Path $PSScriptRoot -Parent
$repoRoot = Split-Path (Split-Path $appRoot -Parent) -Parent
$tools = Join-Path $appRoot "NetScannerDesktop\Assets\Tools"
$prefix = Join-Path $repoRoot "zig-out\windows-app"

if (-not (Get-Command zig -ErrorAction SilentlyContinue)) {
    throw "zig is not on the PATH. Install it with: winget install zig.zig"
}

Push-Location $repoRoot
try {
    & zig build "-Dtarget=x86_64-windows" "-Doptimize=ReleaseFast" --prefix $prefix
    if ($LASTEXITCODE -ne 0) { throw "zig build failed (exit $LASTEXITCODE)." }
} finally {
    Pop-Location
}

New-Item -ItemType Directory -Force -Path $tools | Out-Null
$built = Join-Path $prefix "bin\ns.exe"
$target = Join-Path $tools "ns.exe"
# Copy only a changed engine: MSBuild then has nothing to redo.
if (-not (Test-Path $target) -or
    [System.IO.File]::ReadAllBytes($built).Length -ne (Get-Item $target).Length -or
    (Get-Item $built).LastWriteTimeUtc -gt (Get-Item $target).LastWriteTimeUtc) {
    Copy-Item -Path $built -Destination $target -Force
}
Write-Host "Engine: $target"
