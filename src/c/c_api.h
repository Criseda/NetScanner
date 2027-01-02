// Every C declaration src/c/c_bindings.zig uses. build.zig translates
// this header (b.addTranslateC) into the `c` module, so Zig reads the
// helpers' functions, types and constants from their own headers and
// the two sides cannot drift apart: a field added, resized or reordered
// in C changes the Zig type with it, on every OS's ABI.
//
// ns_socket.h stays out. It holds nothing Zig calls, and it pulls in
// Windows.h, which takes translate-c half a minute.

#include "icmp_ping.h"
#include "multicast.h"
#include "neighbors.h"
#include "resolver.h"
#include "routes.h"
#include "tcp_probe.h"
