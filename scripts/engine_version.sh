#!/bin/sh
# Checks that the engine's version (build.zig.zon) tells the truth, and
# prints it.
#
# Usage: scripts/engine_version.sh [--released]
#
# A version without "-dev" stands for exactly one engine: the one
# released under its tag. An engine that changed since must have moved on
# to the next version's "-dev", or two different engines would call
# themselves the same. CI checks this on every change.
#
# With --released, only a released engine passes: the apps are released
# with nothing else, so every engine users have went through the
# engine's own release first.
#
# Needs the tags (actions/checkout: fetch-depth: 0).
set -eu
cd "$(dirname "$0")/.."

version=$(sed -nE 's/^[[:space:]]*\.version = "([^"]+)",.*/\1/p' build.zig.zon)
[ -n "$version" ] || { echo "error: no .version in build.zig.zon" >&2; exit 1; }
tag=v$version

case "$version" in
  *-dev) released=false ;;
  *)
    if ! git rev-parse --quiet --verify "refs/tags/$tag^{commit}" >/dev/null; then
      released=false # about to be released
    elif git diff --quiet "refs/tags/$tag" HEAD -- src build.zig build.zig.zon; then
      released=true
    else
      echo "error: the engine changed since $tag was released: set .version in build.zig.zon to the next version with -dev" >&2
      exit 1
    fi
    ;;
esac

if [ "${1:-}" = --released ] && [ "$released" = false ]; then
  echo "error: engine $tag is not released yet: release the engine first" >&2
  exit 1
fi
echo "$tag"
