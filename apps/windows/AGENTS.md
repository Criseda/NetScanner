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
- **Icon:** `docs/assets/icon.svg` is the one icon of all three products,
  and `icon-small.svg` its drawing for the smallest sizes. After changing
  them, run `Scripts/make-images.swift` on a Mac for `AppIcon.ico` and the
  Store images, and change the Mac app's `AppIcon.icon` to match.
- `Directory.Build.props` holds every version. Only the headings in
  `CHANGELOG.md` restate one.
- Every user-facing change gets an entry in [CHANGELOG.md](CHANGELOG.md)
  in the same pull request, under the version it will ship in.

## UI and UX

The app should look like Microsoft made it for Windows 11. What must
match the macOS app, and what must not, is in
[docs/features.md](../../docs/features.md).

- WinUI controls first, with their own styles and `ThemeResource`
  brushes, so light, dark and high contrast all work. A custom control or
  a fixed color needs a reason. Look at how File Explorer, Task Manager
  and Settings solve it.
- Page commands go in the page's command area, options used now and then
  in a flyout, and preferences in Settings. Titles use sentence case.
- Every action works from the keyboard, including the row menus (Shift+F10
  and the menu key), and has a name Narrator can read.
- Sizes are in logical pixels. Check 100 % and 200 % scaling, a narrow
  window, and Windows 10, which has no Mica.
