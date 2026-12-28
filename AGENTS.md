# Working in this repo (notes for humans and agents)

No-root operation is the selling point: any change requiring
privileges does not belong here.

## One repository, three products

| Part | Where | Read before changing it |
| --- | --- | --- |
| Engine: `ns`, the scanner (Zig, C) | `src/`, `tests/`, `scripts/`, `docker/` | this file |
| macOS app (SwiftUI) | `apps/macos/` | [apps/macos/AGENTS.md](apps/macos/AGENTS.md) |
| Windows app (WinUI 3) | `apps/windows/` | [apps/windows/AGENTS.md](apps/windows/AGENTS.md) |

- **The engine is the source of truth.** What a scan finds, and what it
  means, is worked out here. The apps choose words, icons and layout.
- **Both apps bundle the engine of the same commit.** There is no
  engine version to pin. After an engine change, rebuild the app to see
  it: `make run-mac`, or any build of the Windows app.
- **A change to `--json` output is one pull request:** the engine
  (every event is in `src/core/events.zig`), its description in
  `docs/README.md`, the examples in `protocol/` that all three test
  suites read, and each app that can be worked on now. Fields and ids
  are only ever added, never renamed.
- **One machine cannot test everything.** The macOS app needs a Mac and
  the Windows app a PC. Do your half, and record the other in
  [docs/features.md](docs/features.md). Never write that something works
  on a system you did not run it on.
- **The apps do the same, but look native.** What must match and what
  must not is in [docs/features.md](docs/features.md).
- **Each product has its own changelog and release**, but the first two
  numbers of a version mean the same everywhere, from 2.0.0 on: 2.1 is
  the same set of features on the engine, macOS and Windows. The last
  number is that product's own fixes. A product that does not have the
  2.1 features yet stays on 2.0.x, and may skip a number to catch up.
  Tags are `v2.1.0` for the engine, `macos-v2.1.0` and `windows-v2.1.0`.
  2.0.0 is where all three start: the features each had when the apps
  moved in here.
- **The engine is released first.** An app is only released with a
  released engine, and its release workflow refuses any other
  (`scripts/engine_version.sh --released`). So the order is: engine,
  then the apps from a commit where the engine has not changed since.
  An app fix that cannot wait for main's next engine gets a branch
  `release/<app version>` from the last engine release's tag: bring the
  fix there by pull request, after main has it, and release from there.

The rest of this file is about the engine.

## Commands

- `make test`: the engine's and the macOS app's tests. `make mac` and
  `make run-mac` build and open the macOS app with the current engine.

- `zig build` — build the `ns` binary (`zig-out/bin/`).
- `zig build test --summary all` — run the full test suite. Must be
  green before any PR.
- `zig build release -Doptimize=ReleaseFast` — all five release
  binaries. CI also builds and tests on Linux, macOS and Windows.
  macOS binaries must be codesigned (see `installExe` in `build.zig`)
  or macOS hides the ARP table, and only a Mac can sign them; the
  release workflow builds on one.

## Releasing

Between releases, `.version` in `build.zig.zon` is the next version
with `-dev` (`2.1.0-dev`), and `ns --version` adds the commit
(`v2.1.0-dev+1a2b3c4`). The first change to the engine after a release
moves it there; CI fails until it does, or two different engines would
share a version.

A release is a PR: take `-dev` off `.version` in `build.zig.zon`, set the
version badges in `README.md` and `docs/README.md`,
and turn `## Unreleased` in `CHANGELOG.md` into the version's section
(`## vX.Y.Z`). Benchmark against the previous release on Linux, macOS
and Windows, and record the differences in the CHANGELOG.

Merging the PR publishes the release; nothing is written by hand.
`.github/workflows/release.yml` sees the new version on main, checks
the CHANGELOG section and the badges, builds and signs all five
binaries on a macOS runner, runs the tests and
`scripts/macos_check.sh` on them, and publishes `vX.Y.Z` at the merge
commit with the CHANGELOG section as its notes and a zip per
platform. A `-dev` version is never released. If it fails, fix the cause on main and press "Run workflow"
on the Release engine workflow (it skips a version already released).

## Changelog per change

This repo keeps a changelog **per change**: every user-facing change
(new flag, changed output, fixed behavior, performance shift) gets an
entry under `## Unreleased` in `CHANGELOG.md` in the same commit or
PR. Create the section if it is missing.

## Tests

- Tests live in `tests/` (`main_test.zig` pulls the rest in).
- Network tests bind loopback listeners they own; they hunt a free
  port and `SkipZigTest` when none is nearby instead of failing.
- **Never write to stdout from a test.** Test binaries running under
  `zig build test` speak the build protocol over stdout
  (`compiler/test_runner.zig`, `--listen=-`); stray writes corrupt
  the stream and hang the runner with no output. `std.debug.print`
  (stderr) is fine. Scans take `stream_results = false` exactly so
  tests can run quietly; the streaming output is verified manually.
- Cloud agents and other sandboxes may fail the suite because of
  their unusual network setup, not because of `ns` (one put its own
  interface on TEST-NET-1, which tests treat as unassigned). Do not
  skip or loosen a test to make such a sandbox pass; say in the PR
  which tests failed and why, and let CI or an ordinary machine
  decide. See "Failures in sandboxes and cloud agents" in
  `docs/README.md`.

## Correct, then complete, then fast

- A scan must not list a host or port that is not there, and must not
  drop one it can prove is there. Speed comes after both: a speedup
  that gets either wrong is a bug, however fast.
- A fix for wrong output may cost time. Measure the cost, state it in
  the CHANGELOG and the PR, and take the cheapest correct path. The
  performance rules below apply to speedups; they are no reason to
  keep wrong output because it was fast.
- "More hosts" counts only real ones. A host found only because ns
  trusted something stale (an old neighbor entry, a cached answer) is
  a false positive, not a gain.

## Performance changes

- A speedup ships only if it measures faster and finds the same or
  more hosts and open ports. Compare ReleaseFast builds, old and new
  interleaved in random order (not hyperfine: it runs one side's batch
  after the other's, so network drift lands on one side), 10+ runs
  each, medians and p90. On Linux, `scripts/bench.py` does this
  against the Docker lab's lossy, filtering and far targets (see
  `docker/README.md`).
- Your network is one data point. Prefer signals the scan observes
  (answers, round trips, kernel state) over constants fitted to one
  router. Say in the PR which networks and OSes were measured and
  which weren't, and reason through the rest: tiny ranges, far hosts,
  hosts that drop or rate-limit probes. A change that helps one case
  and adds a wait to another does not ship.
- A gain has to be worth its code.

## Style

- Human-readable first, compact never at clarity's expense. Doc
  comments explain *why*, not just *what*.
- `zig fmt` the files you touch, and leave the others as they are.
- Match the existing branch-per-change, PR-to-`main` workflow.
