#!/bin/bash
# Builds the ns scan engine that the app bundles, into Engine/ns.
#
# The engine is this repository's own, from the same commit as the app,
# so there is no version to pin and nothing to download. It is built for
# both Mac architectures and joined into one universal binary. Zig
# caches what did not change, so running this again costs little.
#
# Usage:
#   Scripts/build-engine.sh
#
# Output: Engine/ns (gitignored).
#
# The binary is ad-hoc signed here with a reverse-DNS identifier and the
# hardened runtime. macOS hides the kernel ARP table (MAC addresses,
# manufacturers, quiet hosts) from binaries without a real code
# identity. Xcode's Code Sign On Copy re-signs it with the app's
# identity when embedding it, and preserves the identifier and flags.

set -euo pipefail

app_root="$(cd "$(dirname "$0")/.." && pwd)"
repo_root="$(cd "$app_root/../.." && pwd)"
engine="$app_root/Engine/ns"
work="$repo_root/zig-out/mac-app"

command -v zig >/dev/null || { echo "error: zig is not installed (brew install zig)" >&2; exit 1; }

cd "$repo_root"
for arch in aarch64 x86_64; do
    zig build -Dtarget="$arch-macos" -Doptimize=ReleaseFast --prefix "$work/$arch"
done

mkdir -p "$app_root/Engine"
lipo -create "$work/aarch64/bin/ns" "$work/x86_64/bin/ns" -output "$engine.new"
chmod 755 "$engine.new"
codesign --force --sign - --identifier io.github.criseda.netscanner --options runtime "$engine.new" 2>/dev/null
# Moved into place whole: overwriting a signed binary that is running
# makes macOS kill it.
mv -f "$engine.new" "$engine"

echo "Built ns $("$engine" --version) ($(lipo -archs "$engine")) into $engine"
