# NetScanner

![Version](https://img.shields.io/badge/Version-v2.0.0-red)
![Language](https://img.shields.io/badge/Language-0.17.0-orange?logo=zig&logoSize=auto)
![OS](https://img.shields.io/badge/OS-Linux%2C%20MacOS%2C%20Windows-blue)
![License](https://img.shields.io/badge/License-GNU%20GPL--3.0-green)

Command line tool written in Zig for scanning and analyzing local
networks. The root [README](../README.md) is the short version, this
file is the full guide.

## Table of Contents

1. [Usage](#usage)
2. [Installation](#installation)
3. [Build](#build)
4. [Testing](#testing)
5. [Release builds](#release-builds)
6. [Lookup data](#lookup-data)
7. [Linux test lab](#linux-test-lab)
8. [Desktop apps](#desktop-apps)
9. [Branches](#branches)
10. [License](#license)

## Usage

```sh
ns -s <subnet> [options]                   # Find live hosts (example: 192.168.0.0/24)
ns -p <ip> <port-range> [--timeout <ms>]   # Scan one host for open ports (example: 192.168.1.1 1-1024)
ns -s|-p ... --json                        # Machine-readable output, one JSON object per line
ns --help                                 # Display help message
ns --version                              # Display version
```

### Discovery options (`ns -s`)

- `ns -s <subnet>`: Fast TCP, multicast and ARP discovery (default).
  On a subnet this machine is attached to, `ns` also sends one mDNS
  query (`_services._dns-sd._udp.local`) and one SSDP search
  (`ssdp:all`) while the TCP sweep runs, and reports every in-range
  device that answers: phones, printers, TVs and speakers often
  drop TCP but answer these. Replies come back to `ns`'s own
  ephemeral port, so the system's mDNS service is never disturbed,
  and the listener stops with the sweep, so it adds no time. Routed
  ranges skip it (multicast does not cross routers). `--resolve`
  sends two more mDNS queries (`_googlecast._tcp.local` and
  `_airplay._tcp.local`), whose answers carry the device's model. On a
  routed range it asks each host it finds directly instead: first for
  its services, then for its model if it lists one of those two. With
  `--hostname`/`--resolve`, each host is asked for its name as soon as
  it is found, while the sweep goes on, so a phone asleep on Wi-Fi has
  time to answer. A name an mDNS reply already gave is used as is,
  without the per-host lookups.
- `--resolve`: Automatically resolves both hostnames (mDNS port 5353 + NetBIOS port 137 + Reverse DNS PTR) and hardware manufacturers (MAC extraction + OUI database lookup).
- `--hostname`: Resolves hostnames only (mDNS, NetBIOS, Reverse DNS).
- `--vendor`: Resolves MAC addresses and hardware manufacturers only.
- `--oui-file <path>`: Load an external Wireshark `manuf` or IEEE OUI database file.
- `--ping`: Uses ICMP ping sweep instead of TCP plus ARP.
- `--neighbor-table=parent`: For apps that run `ns`: ask the parent
  process for the ARP table instead of reading it (needs `--json`; see
  [below](#neighbor-table-from-the-parent---neighbor-tableparent)).

When `--resolve`, `--hostname`, or `--vendor` is passed, results are formatted into an aligned table:

```text
IP               HOSTNAME                  MAC                MANUFACTURER
192.168.1.1      gateway                   00:50:56:a1:b2:c3  VMware, Inc.
192.168.1.10     nas-storage               00:11:32:11:22:33  Synology Incorporated
192.168.1.25     raspberrypi               2c:cf:67:aa:bb:cc  Raspberry Pi (Trading) Ltd
192.168.1.42     workstation               70:85:c2:44:55:66  ASRock Incorporation
192.168.1.105    smart-light               ec:b5:fa:01:02:03  Philips Lighting BV
192.168.1.140    game-console              fc:ca:40:77:88:99  Sony Interactive Entertainment Inc.
6 hosts up (1.8s)
```

When run without resolution flags, `ns -s` outputs the classic compact numerical list followed by the host count and elapsed time.

### Port scans (`ns -p`)

In a terminal, a status line shows progress while the scan runs (see
[Status line and Ctrl+C](#status-line-and-ctrlc)), then an aligned
table closes the scan:

```text
PORT   SERVICE               IANA             DESCRIPTION
22     SSH                   ssh              The Secure Shell (SSH) Protocol
445    SMB                   microsoft-ds     Windows file sharing (SMB over TCP)
8123   Home Assistant        -                Home Assistant web UI
3 open ports (0.6s)
```

Names come from a table embedded in `ns`, so they cost no network
lookups. It has two sources, kept apart:

- **IANA** (`IANA` column): the service name officially registered for
  the port in the
  [IANA registry](https://www.iana.org/assignments/service-names-port-numbers/).
  `-` means IANA assigns nothing there.
- **Curated overlay** (`scripts/port_overlay.txt`): friendly labels
  ("RDP" rather than `ms-wbt-server`), categories, and common uses of
  ports IANA leaves unassigned or assigns to something else. Without an
  overlay entry, `SERVICE` is the IANA name. Ports common on the
  Internet that IANA leaves unnamed are labelled from what
  [Censys](https://censys.com) and [Shodan](https://www.shodan.io) see
  on them, or from their documented use in Wikipedia's
  [List of TCP and UDP port numbers](https://en.wikipedia.org/wiki/List_of_TCP_and_UDP_port_numbers)
  (CC BY-SA 4.0).

The same table also sets the order ports are tried in: the ones most
often found open come first, ranked by how many Internet hosts Censys
finds with each TCP port open (`scripts/port_counts.json`).

Each connect attempt waits as long as the host's own answers suggest:
`ns` times the ports that answer and waits a little longer than that
(TCP's retransmission formula, between 100 and 500 ms), so a host that
silently drops closed ports costs a fraction of a fixed wait. The
attempts sent before the first answer start out with 500 ms, and are
cut to the learned wait once the host has answered, and the rest of
that opening burst has gone quiet for that long; for a host that
never answers, the wait is 500 ms.
The learned wait is used only when two tries of it fit in 500 ms and
the host has answered at least once within 100 ms, and an unanswered
port gets the second try near the end of the scan, so neither one lost
packet nor a host that stalls for a moment can hide it; on slower links
and more distant hosts each port waits 500 ms once, as before. No port
waits longer than it did with the fixed timeout.
`--timeout <ms>` fixes the wait for every attempt instead, with no
second try: use it for links slower than 500 ms, or to get exactly
the behavior of earlier versions (`--timeout 500`).

### Status line and Ctrl+C

When `ns` writes text to a terminal, it shows one self-updating line on
stderr instead of printing each result as it is found:

```text
⠹ Scanning 192.168.1.0/24… 42% · 7 hosts found
⠼ Identifying devices… 3 of 9
```

The line is cleared when the scan ends, and the results print once, as
the summary. Scans that finish in under 0.2s never show it.

The spinner and punctuation need a UTF-8 terminal. On macOS and Linux
that is read from the locale (`LC_ALL`, `LC_CTYPE`, then `LANG`, e.g.
`en_GB.UTF-8`); on Windows, from the console's code page (65001 is
UTF-8). Anywhere else the line falls back to ASCII:
`| Scanning 192.168.1.0/24... 42% - 7 hosts found`. `ns` never changes
the console's code page itself.

Press **Ctrl+C** to stop early. Probes already in flight finish (each
is capped by its timeout), then the results so far print with
`interrupted` on the closing line, e.g. `7 hosts up (1.5s, interrupted)`.
Press Ctrl+C again to quit at once. Either way `ns` exits as an
interrupted program does (killed by SIGINT, status 130 in shells;
`STATUS_CONTROL_C_EXIT` on Windows), so scripts never mistake a stopped
scan for a complete one.

Piped or redirected output (`ns -s ... > hosts.txt`, `| grep`) and
`--json` keep streaming every result line by line, with no status line,
and Ctrl+C stops them immediately as before. The same applies when
stderr alone is redirected, in terminals that set `TERM=dumb` (Emacs
shell mode, for one), which cannot redraw a line, and in terminals that
report a size of zero (a pseudo terminal nobody sized, as some CI
runners use), where the line cannot be drawn.

### Machine-readable output (`--json`)

Add `--json` to `-s` or `-p` for one JSON object per line on stdout
(NDJSON), for scripts and frontends such as the [desktop apps](#desktop-apps). Every
line has a `type`; events stream as they happen, and `summary` is
always last:

```text
{"type":"start","mode":"subnet","cidr":"192.168.1.0/24","first":"192.168.1.0","last":"192.168.1.255"}
{"type":"host","ip":"192.168.1.10","source":"tcp"}
{"type":"host","ip":"192.168.1.25","source":"arp"}
{"type":"host_detail","ip":"192.168.1.10","hostname":"nas-storage","mac":"00:11:32:11:22:33","vendor":"Synology Incorporated","kind":"nas"}
{"type":"summary","hosts":2,"elapsed_ms":1843}
```

- `host.source` is `tcp`, `mdns`, `ssdp`, `arp` or `ping` (`--ping`
  scans): how the host was first seen. Text output tags non-TCP
  hosts the same way, e.g. `Host 192.168.1.25 is online (mdns)`.
  More sources may be added; treat an unknown value as just another
  way the host was found.
- `host_detail` lines appear only with `--resolve`, `--hostname` or
  `--vendor`, one per host, after the sweep. Only requested fields are
  present; unresolved ones are `null`.
- `host_detail.kind`, with `--resolve` only, is what kind of device the
  host is: `router`, `computer`, `phone`, `tablet`, `tv`, `speaker`,
  `console`, `camera`, `nas`, `printer` or `home` (smart home), and
  `null` when `ns` cannot tell, which is common. A host that a default
  route of this computer leads to is a `router`, whatever else it says
  about itself. The best default route of each network connection
  counts, so a VPN that takes over the default route does not hide the
  network's own router. On a computer in two networks with the same
  addresses, only the router of the network the scan reaches counts.
  `ns` reads the routing table without special rights; when it cannot,
  and for every other host, the kind comes from the host's SSDP reply,
  then its name, then the model it gives for Google Cast or AirPlay,
  then the mDNS services it lists, then its manufacturer. A speaker with
  a screen, such as a Nest Hub, is a `speaker`. It costs two multicast
  queries, or on a routed range one to three queries per host, and no
  waiting. More kinds may be added. Frontends should pick their own
  words and icons.
- Port scans stream one `port` event per open port, in the order they
  are found (the ports most often open are tried first), and end with
  `{"type":"summary","open_ports":[22,3389,8123],"elapsed_ms":512}`, sorted:

  ```text
  {"type":"port","port":22,"service":"SSH","iana":"ssh","description":"The Secure Shell (SSH) Protocol","category":"remote"}
  {"type":"port","port":3389,"service":"RDP","iana":"ms-wbt-server","description":"Remote Desktop Protocol (Windows)","category":"remote"}
  {"type":"port","port":8123,"service":"Home Assistant","iana":null,"description":"Home Assistant web UI","category":"home","web":"http"}
  ```

  `service` is the display name, `iana` the officially registered name
  (`null` for ports known only from common use), and `category` one of
  `web`, `remote`, `file`, `mail`, `dns`, `database`, `directory`,
  `media`, `printing`, `messaging`, `voip`, `network`, `vpn`, `proxy`
  or `home`. All four are always present and `null` when unknown.
  Frontends should pick their own text for categories.

  `web` is there only for ports known to serve a web page, and says how
  a browser should open it: `http` or `https`. It does not follow from
  the category: Home Assistant has a web page, too. It is what usually
  runs on the port, like the name. `ns` does not ask the port, so the
  page can still be missing or use the other one. Treat a value you do
  not know as if the field were not there.
- `off_network` comes at most once, in a port scan of a private address,
  and explains a silence: the host has not answered anything so far, and
  this computer is not on its network and has no route of its own to it,
  such as that of a VPN. It is about half a second into the scan, or at
  the end of one with fewer than 100 ports:

  ```text
  {"type":"off_network","ip":"10.20.30.40"}
  ```

  The host may still be reachable, through a router that knows the way,
  so the scan goes on. If it does answer, be it only to refuse a port,
  `{"type":"answered","ip":"10.20.30.40"}` takes the event back, at most
  once. Without an `answered`, the end of the scan says nothing about the
  ports of the host. `ns` asks the system which route it would take: it
  reports nothing when the system does not say, which on Linux includes
  having no route at all. Without `--json`, both are lines on stderr.
- `progress` events report how far a scan has got, since results alone
  cannot (closed ports and silent IPs print nothing):

  ```text
  {"type":"progress","phase":"sweep","done":120,"total":254}
  ```

  | Scan | `phase` | `done` / `total` |
  |---|---|---|
  | `-p` | `ports` | ports probed / ports in range |
  | `-s` (TCP or `--ping`) | `sweep` | IPs probed / usable hosts |
  | `-s` (TCP) | `arp` | ARP-table entries checked / entries the sweep missed |
  | `-s --resolve` / `--hostname` | `identify` | hosts resolved / hosts found |

  `arp` covers the check of quiet hosts that ignored the TCP probe but
  sit in the ARP table. A host the OS confirmed seconds ago counts as
  up at once and is not part of the phase: one the OS marks reachable
  (Linux and Windows), or one that was not in the table before the
  scan, so the OS resolved it during the sweep (every OS, macOS
  included). Each other entry gets one ping (about 1s at
  most) before it counts as up; on Windows, one that drops the ping
  then gets an ARP request (SendARP), which a host that has left takes
  about 3s to fail. An event goes out only when the whole percentage
  changes, so a phase emits at most about 100 lines whatever its size.
  Within a phase `done` only increases, and each phase ends with exactly
  one `done == total` event. A phase with nothing to do (no ARP entries
  to check, no hosts to name) sends no events. A phase may skip counts, so show the latest event rather than
  counting them. A `host` or `port` event always comes before the
  progress event that counts it. Phases arrive in table order, and
  `summary` still comes last. Text output has no progress lines.
- Input errors print `{"type":"error","message":"..."}` and exit with
  status 1. Diagnostics (warnings) stay on stderr as plain text.

In both modes, invalid input exits with status 1 and a successful scan
(even one that finds nothing) exits with 0.

#### Neighbor table from the parent (`--neighbor-table=parent`)

For apps that run `ns`: MAC addresses, manufacturers and the quiet
hosts of the `arp` phase all come from the OS's neighbor (ARP) table.
macOS hides that table from a program started by an app that is not
Developer ID signed, while the app itself can still read it. With
`ns -s ... --json --neighbor-table=parent`, `ns` asks its parent for
the table instead of reading it, and handles the answer exactly as it
would its own read: which entries prove a host, the confirming pings
and the manufacturer lookup all stay in `ns`.

Each time `ns` needs the table (before and after the sweep; once after
`--ping` sweeps) it prints a request on stdout and waits for one line
on stdin:

```text
ns  -> {"type":"neighbors_request","id":1}
app <- {"type":"neighbors","id":1,"entries":[{"ip":"192.168.1.1","mac":"aa:bb:cc:dd:ee:ff","state":"stale"}]}
```

- `id` counts up from 1; the reply carries the request's `id`.
- `entries` is the IPv4 table as read, in any order. `mac` (`:` or `-`
  separated) and `state` may be left out or `null`. `state` is
  `reachable` when the OS confirmed the entry within the last few
  seconds and `stale` otherwise. Send Linux's DELAY as `stale`: it
  means the entry was used, not answered, and the sweep's own connect
  puts every stale entry in range there. macOS keeps no such state, so
  send `stale` (or nothing) there. Unreadable entries, multicast addresses
  and broadcast MACs are skipped, so the table can be sent unfiltered.
- A parent that cannot read the table answers
  `{"type":"neighbors","id":1,"error":"..."}`, and `ns` reads it
  itself, as without the flag. So it does when no answer comes within
  2 seconds or stdin closes, and then it stops asking for the rest of
  the scan.

The flag needs `--json`, and is not available on Windows, which never
hides the table. `--neighbor-table=kernel`, the default, reads it
directly.

## Installation

With [Homebrew](https://brew.sh), on macOS and Linux:

```sh
brew install criseda/tap/netscanner
```

Or download a prebuilt binary from
[GitHub Releases](https://github.com/Criseda/NetScanner/releases)
(v1.0.0 and later), or build from source as described below, which needs
[Zig](https://ziglang.org/) 0.17.0 (see `build.zig.zon`).

## Build

To build for your platform from source:

```sh
cd /path/to/repo     # Change to the project directory
zig build            # Build the project
./zig-out/bin/ns --help
```

Between releases, `ns --version` names the next version and the commit
it was built from, e.g. `v2.1.0-dev+1a2b3c4`.

## Testing

```sh
zig build test --summary all
```

CI runs the same two commands on Linux, macOS and Windows (see
`.github/workflows/ci.yml`).

### Failures in sandboxes and cloud agents

The suite talks to the real network stack: it binds loopback ports,
connects, pings, opens multicast sockets and reads the neighbor table.
It assumes an ordinary machine, one with a working loopback and a
plain LAN or no network at all. Containers, CI sandboxes and cloud
coding agents (Claude Code on the web and similar) often have network
setups no ordinary machine has, and some tests can then fail although
`ns` is fine. Tests skip what an environment cannot do (no free port,
no unprivileged ping), but they cannot tell an unusual network from a
broken `ns`.

Seen so far: a cloud agent's sandbox put its own `eth0` at
`192.0.2.2/24`, with its gateway at `192.0.2.1` (#90). Several tests
use TEST-NET-1 (`192.0.2.0/24`) as the range no machine is ever on:
there, a connect to `192.0.2.1` was refused instead of timing out, and
`MulticastSocket.localAddress` found the subnet attached. Other setups
that could break tests the same way:

- an egress proxy or firewall that answers, resets or drops every
  outbound connect itself;
- ICMP, multicast or the neighbor table filtered, emulated or missing;
- a loopback with unusual limits on ports, sockets or open files.

When the suite fails in such an environment, run it on an ordinary
machine (or let CI run it) before you change anything. If it passes
there, the environment is the cause: say so in the PR, and leave the
test alone instead of skipping or loosening it to suit that sandbox.
A failure on an ordinary machine is a real bug either way.

## Release builds

Maintainers build all five release binaries with:

```sh
zig build release -Doptimize=ReleaseFast
```

Binaries land in `zig-out/releases/`, one folder per platform
(`windows`, `macos-x86_64`, `macos-arm64`, `linux-x86_64`,
`linux-arm64`).

`zig build` ad-hoc codesigns the macOS binaries when it runs on a Mac,
and without that signature macOS 27 hides the ARP table (no MAC
addresses, manufacturers or quiet hosts). Cross-built macOS binaries
are left unsigned. Published releases are built on a macOS runner by
`.github/workflows/release.yml`, which also checks the signed binary
with `scripts/macos_check.sh`; run that script yourself, from a
shell, to check a build of your own.

## Lookup data

Manufacturer and port names come from pre-packed tables embedded in
`ns` (`src/core/data/*.bin`). Regenerate them with Python 3; each
script downloads its upstream source, or takes a local copy as its
first argument to run offline:

```sh
python scripts/generate_oui.py     # Wireshark manuf -> oui.bin
python scripts/generate_ports.py   # IANA registry + port_overlay.txt + port_counts.json -> ports.bin
```

`generate_ports.py` prints which ports were added, removed or renamed,
and how the scan order changed; paste that into the PR. Curated port
names live in `scripts/port_overlay.txt`, which documents its own
format. Open-port counts live in `scripts/port_counts.json`, a Censys
report saved as-is (the generator's docstring says how to rerun it);
the run lists the most common ports still without a name. Commit the
regenerated `.bin` together with any overlay or count change.

## Linux test lab

`docker/README.md` describes a virtual LAN for testing on Linux
without owning a Linux box. Windows and macOS cannot be
containerized, so those are tested on real hosts directly.

## Desktop apps

Two graphical apps, in `apps/`, run the `ns` engine
(through [`--json`](#machine-readable-output---json)) and show its
results in a native window. They hold no scanning logic, so every scan
speed-up and discovery fix in `ns` reaches them on their next release.

| App | Platform | Install |
| --- | --- | --- |
| [NetScanner for Windows](../apps/windows/README.md) | Windows 10 1809+ and Windows 11 (WinUI 3) | Installer or portable zip from Releases, tags `windows-v…` |
| [NetScanner for macOS](../apps/macos/README.md) | macOS 26 and later (SwiftUI) | `brew install --cask criseda/tap/netscanner-app`, or the zip from Releases, tags `macos-v…` |

Bugs in all three are reported in this repository, with a label for the
part they are in (`engine`, `macos`, `windows`). What the apps must have
in common is in [features.md](features.md).

## Branches

`main` is the only long lived branch. The old `develop` branch was
merged into `main` and deleted.

## License

GNU GPL-3.0, see [LICENSE](../LICENSE).
