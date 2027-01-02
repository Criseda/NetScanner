#!/bin/sh
# macos_check.sh - Check a built macOS `ns` for what only a real Mac can
# show: the code signature macOS 27 wants before it shows the ARP table,
# and scans that rely on it. CI runs this on every change, and the
# release workflow runs it on the binary it is about to publish (see
# .github/workflows/).
#
# Run it from a shell, as CI does. macOS also hides the ARP table when
# the parent process is a third-party program, which is why the unit
# tests (started by Zig's build runner) see an empty table and cannot
# check this.
#
# usage: scripts/macos_check.sh <ns binary> [version]
#   version: also check that `ns --version` reports it (e.g. 1.8.0). One
#   between releases (2.1.0-dev) is followed by its commit.
set -eu

NS=$1
IDENTIFIER=io.github.criseda.netscanner
WORK=$(mktemp -d)
LISTENER=
cleanup() {
  if [ -n "$LISTENER" ]; then
    kill "$LISTENER" 2>/dev/null || true
    wait "$LISTENER" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}
pass() { echo "ok: $*"; }

# 1. Signed with the identifier macOS needs (installExe in build.zig).
#    The linker's default signature, or a plain `codesign -s -`, gets
#    an empty ARP table.
codesign --verify "$NS" || fail "$NS has no valid signature"
codesign -dv "$NS" 2>&1 | grep -qx "Identifier=$IDENTIFIER" ||
  fail "$NS is not signed as $IDENTIFIER: $(codesign -dv "$NS" 2>&1 | grep Identifier)"
pass "signed as $IDENTIFIER"

# 2. The version it reports.
if [ $# -ge 2 ]; then
  reported=$("$NS" --version)
  case "$reported" in
    "v$2" | "v$2+"*) ;;
    *) fail "ns --version says '$reported', not 'v$2'" ;;
  esac
  pass "reports $reported"
fi

# 3. A port scan finds a port this script listens on (on a port the
#    system picks, so nothing else on the runner can be in the way).
python3 -c '
import socket, sys, time
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen(16)
with open(sys.argv[1], "w") as f:
    f.write(str(s.getsockname()[1]))
time.sleep(120)
' "$WORK/port" &
LISTENER=$!
for _ in $(seq 1 50); do
  [ -s "$WORK/port" ] && break
  sleep 0.1
done
PORT=$(cat "$WORK/port")
summary=$("$NS" -p 127.0.0.1 "$((PORT - 5))-$((PORT + 5))" --json | tail -n 1)
echo "$summary" | grep -Eq "\"open_ports\":\[([0-9]+,)*$PORT[],]" ||
  fail "ns -p did not find listening port $PORT: $summary"
pass "ns -p finds a listening port"

# 4. The in-process ping (an unprivileged ICMP socket).
"$NS" -s 127.0.0.1/32 --ping --json | grep -q '"type":"host","ip":"127.0.0.1","source":"ping"' ||
  fail "ns -s --ping did not find 127.0.0.1"
pass "ns -s --ping finds 127.0.0.1"

# 5. The routing table: ns must call the gateway the router. And the ARP
#    table: ns must read the gateway's MAC, as arp(8) shows it.
#    macOS keeps no reachability state, so ns lists an entry only once
#    it answers (a ping, here): a gateway that answers no ping gives
#    nothing to check, nor one missing from arp(8), and the check is
#    skipped rather than failed.
gateway=$(route -n get default 2>/dev/null | awk '/gateway:/ { print $2 }')
if [ -z "$gateway" ]; then
  echo "skipped: no default gateway, so no ARP entry to read"
  exit 0
fi
if ! ping -c 1 -t 2 "$gateway" >/dev/null 2>&1; then
  echo "skipped: the gateway $gateway answers no ping, so ns rightly does not list it"
  exit 0
fi
# Pinged as above, so ns finds what this script just did, with or without
# an ARP entry. Should it answer no more, there is nothing to check.
"$NS" -s "$gateway/32" --ping --resolve --json >"$WORK/scan" 2>&1 || true
detail=$(grep "\"type\":\"host_detail\",\"ip\":\"$gateway\"" "$WORK/scan" || true)
case "$detail" in
  *'"kind":"router"'*) pass "reads the default route (gateway $gateway is the router)" ;;
  "") echo "skipped: ns got no ping answer from the gateway $gateway" ;;
  *) fail "ns did not recognise the gateway as the router: $detail" ;;
esac
# arp(8) drops leading zeros ("a:b:..."); ns prints two digits each.
expected=$(arp -n "$gateway" | awk '{ print $4 }' | tr 'A-F' 'a-f' |
  awk -F: 'NF == 6 { for (i = 1; i <= 6; i++) printf "%s%s%s", (i > 1 ? ":" : ""), (length($i) == 1 ? "0" : ""), $i }')
if [ -z "$expected" ]; then
  echo "skipped: arp(8) has no MAC for the gateway $gateway either"
  exit 0
fi
"$NS" -s "$gateway/32" --vendor --json >"$WORK/scan" 2>&1 || true
grep -q "\"type\":\"host_detail\",\"ip\":\"$gateway\",\"mac\":\"$expected\"" "$WORK/scan" || {
  echo "ns -s $gateway/32 --vendor --json said:" >&2
  cat "$WORK/scan" >&2
  fail "ns did not read the gateway's MAC $expected from the ARP table"
}
pass "reads the ARP table (gateway $gateway is $expected)"
