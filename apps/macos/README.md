<img src="../../docs/assets/icon.svg" width="96" alt="">

# NetScanner for macOS

[![CI](https://github.com/Criseda/NetScanner/actions/workflows/ci.yml/badge.svg)](https://github.com/Criseda/NetScanner/actions/workflows/ci.yml)
![macOS](https://img.shields.io/badge/macOS-26%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift)
![License](https://img.shields.io/badge/License-GNU%20GPL--3.0-green)

A native macOS app for [NetScanner](../../README.md), the fast LAN
scanner. Find every device on your network, then see which
services each one offers. No administrator rights needed.

No scanning logic lives here: the app runs the bundled `ns` engine and
shows its results in a SwiftUI interface built for macOS 26 and later
(Liquid Glass). It is the Mac sibling of
[NetScanner for Windows](../windows/README.md).

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask criseda/tap/netscanner-app
```

Or download `NetScanner-<version>.zip` from
[Releases](https://github.com/Criseda/NetScanner/releases), under tags
that start with `macos-v` (0.2.0 and older are in the
[old repository](https://github.com/Criseda/NetScanner-MacOS/releases)).
The app is not notarized by Apple yet, so macOS blocks the first launch:
open it once, then choose **Open Anyway** in System Settings ▸ Privacy
& Security.

The `ns` command-line scanner is in the same tap:
`brew install criseda/tap/netscanner`.

## Features

- **Discovery**: TCP, mDNS, SSDP and ARP discovery of a subnet (or ICMP
  ping), with hostnames; this Mac's networks are one click away.
- **Port scan**: open TCP ports with service names, categories and IANA
  assignments, and one-click "Open in Browser" for web services.
- Sortable, searchable tables with customizable columns, an inspector
  for device details, copy as text, and CSV export.
- Keyboard shortcuts: ⌘R scan, ⌘. stop, ⌘1 / ⌘2 switch screens,
  ⌘F search, ⇧⌘E export. Actions are in the menu bar too.

## Build

Requires Xcode 26 or later.

```sh
Scripts/build-engine.sh    # builds the ns engine from this repository; needs Zig
open NetScanner.xcodeproj  # then Run
```

Tests for everything that is not UI:

```sh
swift test --package-path Packages/NetScannerKit
```

See [AGENTS.md](AGENTS.md) for the architecture, conventions and
release notes.

## License

GNU GPL-3.0, see [LICENSE](LICENSE).
