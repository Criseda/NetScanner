# Example engine output

Lines `ns --json` can print, read by the tests of the engine and of
both apps. One that changes here changes for all three, so an app that
cannot read what the engine sends fails in CI, whichever machine the
change was made on.

- `discovery.ndjson`: `ns -s 192.168.1.0/24 --resolve --json`.

The devices are made up. Never paste a scan of a real network here. The
protocol itself is described in [docs/README.md](../docs/README.md),
under "Machine-readable output".
