# Working in this repo (notes for humans and agents)

Read [the root AGENTS.md](../../AGENTS.md) first: it covers the whole
repository, and how a change crosses the engine and the apps.

NetScanner for macOS is a native SwiftUI frontend for the Zig LAN
scanner (`ns`) at the top of this repository. It is the macOS sibling of
the Windows app in `apps/windows`: same engine, same features, but
written to feel like an app Apple could have shipped. Paths here are
relative to `apps/macos/`.

The goals, in order:

1. **Clean, maintainable code.** Someone new should understand any file
   in one read. This matters more than cleverness or brevity.
2. **Performance.** Scans take about a second; the UI must never be the
   slow part, even with thousands of hosts or open ports.
3. **A real Mac app.** Follows the Human Interface Guidelines and the
   macOS 26+ design language (Liquid Glass), and is shippable as a
   Homebrew cask and, later, on the Mac App Store.

## The engine is the source of truth

No scanning logic lives here. The app runs the bundled `ns` binary with
`--json`, reads its NDJSON event stream, and shows the results. If a
feature needs new scanning behavior, it belongs in the engine (with its
tests and CHANGELOG entry), in the same pull request.

The event protocol is documented in `docs/README.md` at the root
("Machine-readable output"). Key rules the parser must keep honoring:

- One JSON object per line, each with a `type`: `start`, `host`,
  `host_detail`, `port`, `progress`, `summary`, `error`, and
  `neighbors_request`, which the app answers (see "The app reads the ARP
  table for the engine" below).
- Unknown `type`s and unknown `host.source` / `host_detail.kind` /
  `port.category` values are
  normal (the engine adds them over time): ignore unknown types, show
  unknown sources and categories by their own name. Never crash or drop
  the host.
- `progress` is per phase (`sweep`, `arp`, `identify`, `ports`), may
  skip counts, and `done` only increases within a phase. Show the
  latest event, never count them.
- Input errors come as `{"type":"error"}` with exit status 1;
  diagnostics stay on stderr as plain text.

The app only ever runs the `ns` it ships with (in
`NetScanner.app/Contents/Helpers/ns`). It never downloads code, so a new
engine reaches users as a new app release, which is also what the App
Store requires. Debug builds alone honor `NETSCANNER_ENGINE=/path/to/ns`
to try an unreleased engine.

### macOS specifics that bite

- **Code identity.** macOS hides the kernel ARP table from binaries
  without a real code identity. `Scripts/build-engine.sh` ad-hoc signs
  `Engine/ns` with the identifier `io.github.criseda.netscanner` and the
  hardened runtime; the target's "Embed Scan Engine" Copy Files phase
  (Code Sign On Copy) re-signs it with the app's identity and preserves
  that identifier. Do not drop the pre-signing.
- **Local Network privacy.** The app is the responsible process for
  `ns`, so `NSLocalNetworkUsageDescription` in `Config/Info.plist` is
  what makes the system ask the user once. Until they answer, local
  traffic fails silently, so a scan that is the app's first network use
  finds only this Mac. To avoid that, `LocalNetworkPermission` (in
  NetScannerKit) runs at launch and whenever the app becomes active
  without access: it advertises and browses a private Bonjour service
  (`_netscanner._tcp`, listed under `NSBonjourServices`), which shows
  the prompt and reports granted, denied or undetermined. Scans wait
  for that answer (the status capsule says so); a denial blocks
  Discovery with a screen that links to Privacy & Security. Port scans
  still run, since the host may be off the local network. The grant
  belongs to the app's code signature, so a build signed differently
  (ad-hoc vs. a team certificate) is a new app to macOS and is asked
  again.
- **The app reads the ARP table for the engine.** On macOS 27 the
  kernel hides the ARP table from the `sysctl(NET_RT_FLAGS,
  RTF_LLINFO)` dump (it returns 0 bytes, with no error and nothing
  logged) unless the process chain is trusted. Measured with a test app
  and the bundled `ns` (October 2026):
  - The app's **own process** can always read the table, even when it
    is ad-hoc signed.
  - **Children of an ad-hoc signed app** (Xcode's "Sign to Run
    Locally", which is what `CODE_SIGN_IDENTITY = "-"` gives) always
    get an empty table. That holds for every child: `ns` with any
    signature, Apple's own `/usr/sbin/arp`, children started through
    `/bin/sh` or `/usr/bin/env`, and children that disclaim
    responsibility. An Apple Development certificate (free personal
    team) does not help either.
  - **Children of a Developer ID signed, notarized app** that
    LaunchServices started can read it; a non-Apple binary between the
    app and `ns` hides it again.

  So discovery scans run `ns` with `--neighbor-table=parent` (see
  "Neighbor table from the parent" in the root `docs/README.md`). Each
  time `ns` needs the table it prints
  `{"type":"neighbors_request","id":N}` and waits up to 2 seconds for
  one line on stdin. `EngineRun` answers from the stdout handler (off
  the main actor) with `NeighborTable.read()`, a pure Swift port of the
  engine's `macos_dump` in `src/c/neighbors.c`: the raw table, every
  entry `stale`, no filtering. Everything an entry means (which hosts
  it proves, the confirming pings, the manufacturer lookup) stays in
  the engine. If the read fails the reply carries an `error` and `ns`
  reads the table itself. This works with any signature, so MAC
  addresses, manufacturers and ARP-found quiet hosts show in ad-hoc
  Debug builds too. Keep `ns` spawned directly by the app, keep its
  stdin a pipe the app owns, and keep `ns` signed with a reverse-DNS
  identifier (`io.github.criseda.netscanner`).
- **Script sandboxing.** `ENABLE_USER_SCRIPT_SANDBOXING` is on. Build
  phases must declare their inputs and outputs, and tools that write
  temporary files next to outputs (codesign) fail inside it, which is
  why the engine is signed by its build script rather than a build
  phase.

## Layout

```
NetScanner.xcodeproj         Xcode project (folders are synchronized: add
                             files on disk, no project edits needed)
NetScanner/                  The app target: SwiftUI only
  App/                       App entry, scenes, commands, app-wide state
  Features/Discovery/        Host discovery (ns -s)
  Features/PortScan/         Port scan (ns -p)
  Features/Settings/         Settings scene (⌘,) and About
  Shared/                    Small reusable views and view helpers
  Resources/                 Asset catalog, and AppIcon.icon: the layers
                             of docs/assets/icon.svg
Packages/NetScannerKit/      Swift package: everything that is not UI
  Sources/NetScannerKit/
    Engine/                  Process runner, NDJSON line splitter, parser
    Models/                  Host, OpenPort, ScanProgress, ...
    Network/                 IPv4/CIDR types, validation, local subnets
    Storage/                 Results of earlier scans, kept between launches
    Export/                  CSV and plain-text table formatting
    Diagnostics/             What a bug report needs, and what is left out of it
  Tests/NetScannerKitTests/  Swift Testing suites
Config/                      Info.plist (merged into the generated one), Version.xcconfig
Engine/                      ns, built by build-engine.sh (gitignored)
Scripts/                     build-engine.sh, package-release.sh
```

The split is deliberate: `NetScannerKit` has no SwiftUI or AppKit
imports, so its logic is tested with plain `swift test` in seconds,
and the app target stays thin views plus `@Observable` models.

## Commands

```sh
Scripts/build-engine.sh                    # build ns (universal) from this repository; needs Zig
swift test --package-path Packages/NetScannerKit
xcodebuild -project NetScanner.xcodeproj -scheme NetScanner -configuration Debug build
Scripts/package-release.sh                 # Release build zipped for GitHub Releases; prints its SHA-256
```

Xcode does not build the engine: run `build-engine.sh` once after
cloning, or the build stops with a missing-input error for `Engine/ns`,
and again after every engine change, or the app runs the old one.
`make mac` at the root does both steps.

Tests must be green and the app must build without warnings before any
PR.

## Versions

Every version lives in `Config/Version.xcconfig`, and nothing else
restates them:

- `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`: the app.

Raise `CURRENT_PROJECT_VERSION` by one with every release. The engine
has no version here: the app bundles the one of the same commit, and a
release needs that engine to be released first (see the root AGENTS.md).

## Changelog per change

Like the engine, every user-facing change gets an entry under
`## Unreleased` in `CHANGELOG.md` in the same commit or PR.

## Swift style

- Swift 6 language mode with complete strict concurrency. The app target
  defaults to `MainActor` isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION`);
  `NetScannerKit` does not, and its types are explicitly `Sendable`. No
  `@unchecked Sendable`, `nonisolated(unsafe)` or `@preconcurrency`
  unless a comment explains why it is sound.
- UI state is `@Observable` and `@MainActor`. Engine work (process I/O,
  JSON decoding) runs off the main actor; the main actor only receives
  finished, typed events.
- Value types for data (`struct`, `enum`). Classes only for identity
  and observation.
- No force unwraps or `try!` outside tests. Errors are typed enough to
  show the user a sentence, not a stack.
- No third-party dependencies: Apple's frameworks only, and AppKit only
  where SwiftUI has no equivalent.
- Human-readable first. Doc comments explain *why*, not *what*. One
  type per file when the type is more than a few lines.
- User-facing strings are written for `String(localized:)` /
  `LocalizedStringKey` so the app can be localized later; counts use
  `String.inflected` (automatic grammar agreement), never a hand-rolled
  plural.
- Format with `swift format` (Xcode: Editor ▸ Structure ▸ Format File)
  on the files you touch.

## UI and UX

- Native components first: `NavigationSplitView`, `Table`, `.inspector`,
  `.searchable`, `ContentUnavailableView`, `Settings` scene, menu
  `Commands`, SF Symbols. A custom control needs a reason.
- Liquid Glass (macOS 26+): toolbars and sidebars get it from the
  system; don't paint over them. Use `.glassEffect` sparingly, for
  floating chrome over content (the scan status capsule), and
  `.buttonStyle(.glassProminent)` for the one primary action per
  window. Content (tables, text) is never glass.
- Every action is reachable from the keyboard and the menu bar
  (⌘R scan, ⌘. stop, ⌘F search, ⌘C copy rows, ⇧⌘E export) and has an accessibility
  label. Respect Reduce Motion, Reduce Transparency, Increase Contrast,
  Dynamic Type sizes and Dark Mode; test each when touching visuals.
- Plain language. Explain what a scan does and why something failed in
  a sentence a non-network-engineer understands.

## Performance

- Parse lines as they arrive; never wait for the process to exit to
  show results.
- Hosts and ports are keyed by stable IDs (IPv4 as `UInt32`, port
  number) so `Table` diffing stays cheap. Sorting and filtering happen
  once per change of sort/filter/results, not per row render.
- Batch UI updates: coalesce engine events into one main-actor update
  per frame-ish interval rather than one per line. The engine can emit
  hundreds of lines in a burst.
- Measure before optimizing (Instruments: SwiftUI, Time Profiler), and
  say in the PR what was measured.

## Distribution

- **Homebrew** (now): the `netscanner-app` cask in
  [Criseda/homebrew-tap](https://github.com/Criseda/homebrew-tap), next
  to the `netscanner` formula for the `ns` CLI. Pushing a
  `macos-v<version>` tag runs `.github/workflows/release-macos.yml`, which
  checks that the tag is on `main` (or a `release/` branch) and matches `MARKETING_VERSION` and a
  `## <version>` CHANGELOG section, and that the engine is released,
  builds with `Scripts/package-release.sh` and publishes
  `NetScanner-<version>.zip`. Never replace a published release, since
  the cask pins its checksum: a mistake needs a new version. Within a day the tap's daily Bump
  workflow (`.github/workflows/bump.yml`) sees the release through
  livecheck and opens a PR with the cask's new `version` and `sha256`;
  review and merge it. The "latest" release here is always the engine's,
  so the cask must look for this app's tags instead of using
  `:github_latest`:

  ```ruby
  livecheck do
    url :url
    regex(/^macos-v(\d+(?:\.\d+)+)$/i)
    strategy :github_releases
  end
  ```

  The app is ad-hoc signed, not notarized (no paid developer
  account yet), so the official `homebrew/cask` tap will not take it
  and users allow the first launch in Privacy & Security.
- **Developer ID** (later, needs a paid developer account): sign,
  notarize and staple in the release workflow, which removes the
  Gatekeeper prompt and keeps the Local Network grant across updates.
  The official `homebrew/cask` tap also needs notability (90 forks, 90
  watchers or 225 stars for a self-submission).
- **Mac App Store** (later, needs a paid developer account): requires
  App Sandbox. Open questions to verify before committing to it:
  whether the sandboxed app can still read the ARP table for `ns` via
  `sysctl`, and whether `ns`, as its sandboxed child, can open
  unprivileged ICMP sockets and send multicast. The engine (and this
  app) are GPL-3.0; the copyright holder can publish on the App Store,
  but outside contributions would need a CLA or license grant for that.

## Git

Branch per change, PR to `main`. Commit messages say why, in the
imperative.
