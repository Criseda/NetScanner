<img src="../../docs/assets/icon.svg" width="96" alt="">

# NetScanner for Windows

WinUI 3 frontend for the [NetScanner](../../README.md) engine at the top
of this repository. No scanning logic lives here — the app runs the
`ns` engine and shows its results in a Windows 11 style UI: find live
hosts (optionally with hostnames, MAC addresses and manufacturers), then
scan any of them for open ports.

## Download

Get the latest from [Releases](https://github.com/Criseda/NetScanner/releases),
under tags that start with `windows-v` (1.3.0 and older are in the
[old repository](https://github.com/Criseda/NetScannerDesktop/releases)):

- **`NetScanner-Setup-<version>-x64.exe`** (recommended): installs for your
  user account only (no admin prompt), adds a Start menu entry, upgrades in
  place, and uninstalls from Settings > Apps.
- **`NetScanner-<version>-x64-portable.zip`**: extract anywhere and run
  `NetScanner\NetScannerDesktop.exe`.

Both include everything they need (no .NET or Windows App Runtime install)
and run on x64 with Windows 10 1809+ or Windows 11, and on ARM64 with
Windows 11 (through its x64 emulation).
The downloads are not code-signed yet, so Windows SmartScreen may show
"Windows protected your PC": choose **More info > Run anyway**. Checksums
are in `SHA256SUMS.txt` on each release.

To build a release yourself: `pwsh -File Scripts/build-release.ps1`
(needs Visual Studio with the Windows App SDK workload and
[Inno Setup](https://jrsoftware.org/isinfo.php) 6.6 or later).

## Engine binary (not in git)

`ns.exe` is built from the engine at the top of this repository, from
the same commit as the app, and never committed.
`Scripts/build-engine.ps1` builds it into
`NetScannerDesktop/Assets/Tools/` and ships it as app Content, so it also
lands in the MSIX package. The build runs the script automatically and
needs [Zig](https://ziglang.org) on the PATH.

The app only ever runs the `ns.exe` it ships with. It never downloads
code, so a new engine always reaches users as a new app release (which is
also what the Microsoft Store requires).

## Versions and releases

Every version lives in [`Directory.Build.props`](Directory.Build.props),
and nothing else restates them:

- `Version`: the app. Stamped into the exe, the MSIX manifest (leave
  `Package.appxmanifest` at `0.0.0.0`), the installer and the file names.
- The Windows App SDK, Windows SDK build tools and MVVM Toolkit versions
  shared by the app, package and test projects.

How a release happens:

1. Bump `Version` and give it a section in [CHANGELOG.md](CHANGELOG.md).
   Merging that to main runs **Release Windows app**,
   which builds the installer and portable zip and creates a draft GitHub
   release. While main's engine is not released yet (`ns --version` says
   `-dev`), it waits: release the engine, and the draft follows.
2. Write the notes in the draft, then publish it with the command below,
   which creates the `windows-v<version>` tag. Do not use the web page's
   button: it can mark the app as the repository's "latest" release, which
   the engine's Homebrew formula follows.

   ```sh
   gh release edit windows-v<version> --draft=false --latest=false
   ```
3. Publishing runs **Store package**, which builds
   `NetScanner-<version>.msixupload` (x64 + ARM64) as a workflow artifact.
   Upload it to a new submission in Partner Center. Locally:
   `pwsh -File Scripts/build-store.ps1`.

## Microsoft Store

The Store build is the MSIX package project, not the installer: the Store
signs it, delivers updates, and installs the Windows App Runtime it
depends on. `Name`, `Publisher` and `PublisherDisplayName` in
`Package.appxmanifest` are those of the app reserved in Partner Center
(Product management > Product identity), and Partner Center rejects an
upload with any others. The Store lists the app as **NetScanner IP**,
since NetScanner was taken there, so the package has that name too.

To try the packaged app locally (Developer Mode on), build the package
project and register its layout:

```powershell
Add-AppxPackage -Register "NetScannerDesktop (Package)\bin\x64\Release\AppxManifest.xml"
```

The app only runs the engine it was built with, and reads its `--json`
output. Without that engine it says so and does not scan.

## Develop

Open `NetScannerDesktop.sln` in Visual Studio (2022 17.13+ or newer, with
the .NET and Windows App SDK workloads), with [Zig](https://ziglang.org)
0.17 on the PATH, and press F5 — that builds the
app, builds `ns.exe`, and deploys the MSIX package.

Command line (Visual Studio's MSBuild, not plain `dotnet build`, which
lacks the Appx packaging tasks):

```powershell
& "C:\Program Files\Microsoft Visual Studio\18\Community\MSBuild\Current\Bin\MSBuild.exe" NetScannerDesktop.sln /p:Configuration=Debug /p:Platform=x64 /t:Build /m
```

Tests (parser, validation, list view, CSV) run without Visual
Studio:

```powershell
dotnet test Tests/NetScannerDesktop.Tests
```

The Windows App SDK package is pinned (in `Directory.Build.props`) to the
release that matches the widely installed 1.8 runtime (8000.946). Newer 1.8
builds refuse to start unpackaged on machines that only have that runtime,
so bump it deliberately.

## Layout

- `Directory.Build.props` — app and shared package versions
- `Scripts/build-engine.ps1` — builds `ns.exe` from this repository
- `Scripts/build-release.ps1` — installer and portable zip
- `Scripts/build-store.ps1` — Microsoft Store upload (`.msixupload`)
- `../../.github/workflows/` — CI, Release Windows app, Store package
- `NetScannerDesktop/Models/` — hosts, host details, ports, scan summaries
- `NetScannerDesktop/Services/` — engine runner (`NetScannerService`), output
  parser (`EngineOutputParser` in `NetScannerParser.cs`), validation, settings/history storage, CSV export, `FilteredSortedView`
  and `TableSort` (the sortable result tables)
- `NetScannerDesktop/ViewModels/` — `ScanViewModelBase` (shared scan
  plumbing), `DiscoveryViewModel`, `PortScanViewModel`, `SettingsViewModel`
- `NetScannerDesktop/Views/` — `DiscoveryPage`, `PortScanPage`,
  `SettingsPage` (includes About), `PageHelpers`, `WrapPanel` (scan toolbars)
- `Tests/NetScannerDesktop.Tests/` — xUnit tests for the WinUI-free code

App data lives in `%LOCALAPPDATA%\NetScanner\` (`settings.json`,
`history.json`, `devices.json`); crash details go to `%TEMP%\NetScannerDesktop.crash.log`.
