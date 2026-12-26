# Working on the Windows app (notes for humans and agents)

Read [the root AGENTS.md](../../AGENTS.md) first. This is the WinUI 3
app for Windows 10 1809 and later. [README.md](README.md) has the
layout, versions, release steps and Store notes.

- **It needs Windows.** On a Mac or Linux you can edit it, but not build
  or run it. Leave untested changes to CI, and add what still needs a
  person at a Windows machine to the feature table in
  [docs/features.md](../../docs/features.md).
- **No scanning logic here.** The app runs the bundled `ns.exe --json`.
  `Scripts/build-engine.ps1` builds it from this repository before every
  app build, so Zig must be on the PATH.
- **Tests:** `dotnet test Tests/NetScannerDesktop.Tests`. They compile
  the WinUI-free sources in directly, so keep parsing, validation,
  sorting and export free of `Microsoft.UI.*` and `Windows.*`.
- **Build:** Visual Studio's MSBuild, not `dotnet build` (see README).
- `Directory.Build.props` holds every version. Nothing else restates one.
