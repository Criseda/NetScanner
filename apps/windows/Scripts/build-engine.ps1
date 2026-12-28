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

# Plain .NET instead of Get-FileHash: when MSBuild runs from a PowerShell 7
# terminal, the Windows PowerShell that runs this script inherits pwsh's
# PSModulePath and cannot load that cmdlet's module.
function Get-Sha256([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return [System.BitConverter]::ToString($sha.ComputeHash([System.IO.File]::ReadAllBytes($path))) }
    finally { $sha.Dispose() }
}

# Copy only a changed engine: MSBuild then has nothing to redo. Compared by
# content, since Zig keeps the old date of an engine it takes from its cache,
# as after checking out an older commit. The copy gets today's date for the
# same reason: MSBuild passes on only a file newer than the last one.
if (-not (Test-Path $target) -or (Get-Sha256 $built) -ne (Get-Sha256 $target)) {
    Copy-Item -Path $built -Destination $target -Force
    [System.IO.File]::SetLastWriteTimeUtc($target, [System.DateTime]::UtcNow)
}
Write-Host "Engine: $target"
