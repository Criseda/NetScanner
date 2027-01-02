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

The apps' Export buttons write the same columns, whichever app is used:

| File | Exported after |
| --- | --- |
| `export/hosts.csv` | `discovery.ndjson`, with the ports of `ports.ndjson` known for 192.168.1.10 |
| `export/ports.csv` | `ports.ndjson` |

`kind` is the id the engine gives. `status` is `new`, `not_seen` or empty:
a device that was not seen is listed with the time it last was. Scripts read these files, so columns
are only ever added, at the end. The tests of both apps compare their
export with them. The macOS app leaves `status` empty until it can tell
(#121).

`networks.json` has cases of when a computer is on the same network as
before. Both apps save results and show them only there, so the rule has
to be the same. The Windows app's tests read it; the macOS app is to
follow (#119).

`device-changes.json` has cases of which devices are new after a scan, and
which were not seen, given the earlier scans of that network in order.
`ping` is true for a scan with `--ping`.
Here too the Windows app's tests read it, and the macOS app is to follow
(#121).

The devices are made up. Never paste a scan of a real network here. The
protocol itself is described in [docs/README.md](../docs/README.md),
under "Machine-readable output".

A new kind of event goes in `src/core/events.zig`, and here.
