# Example engine output

Lines `ns --json` can print, read by the tests of the engine and of
both apps. The engine's tests write every kind of event and compare it
with these files, and the apps' tests read them. So a change to the
output fails in CI until the examples say the same, and then until both
apps can read them, whichever machine the change was made on.

| File | Printed by |
| --- | --- |
| `discovery.ndjson` | `ns -s 192.168.1.0/24 --resolve --json` |
| `ports.ndjson` | `ns -p 192.168.1.10 1-1024 --json` |
| `error.ndjson` | `ns -s 192.168.1.0/33 --json` |
| `neighbors.ndjson` | `--neighbor-table=parent`: the request `ns` prints, then the answer the macOS app sends |

The devices are made up. Never paste a scan of a real network here. The
protocol itself is described in [docs/README.md](../docs/README.md),
under "Machine-readable output".

A new kind of event goes in `src/core/events.zig`, and here.
