#ifndef ROUTES_H
#define ROUTES_H

#include <stddef.h>

// Reading the IPv4 routing table, for src/core/default_route.zig. None
// of it needs privileges or sends anything to the network.

/// A default route: its router, the index of its interface, and its
/// metric. Of two on one interface, the lower metric is the one in use.
typedef struct {
  unsigned char router[4];
  unsigned int interface_index;
  unsigned int metric;
} ns_default_route;

/// Windows: the default routes whose interface is connected, at most
/// `cap` of them, from GetIpForwardTable2. Returns how many were written
/// to `out`, 0 when the table cannot be read.
size_t list_default_routes(ns_default_route *out, size_t cap);

/// Linux and macOS: the routes as the kernel lays them out, message
/// after message: netlink RTM_GETROUTE on Linux, the sysctl route dump
/// of routes through a gateway on macOS. On success returns 0 and a
/// malloc'd buffer the caller releases with free_dump(); -1 on failure.
int dump_routes(unsigned char **out, size_t *out_len);

/// The index of the interface this computer reaches `ip` through now,
/// by asking the system which route it would take. Returns 0, or -1
/// when there is none or the system does not say.
int interface_to(const unsigned char ip[4], unsigned int *interface_index);

/// Whether a packet to `ip` would take the default route, which leads to
/// everywhere, rather than one for its own network: 1 when it would, or
/// when there is no route to it at all, 0 when it would not, -1 when the
/// system does not say. Half a default route, as VPNs set two of to get
/// ahead of the real one, counts as one.
int takes_default_route(const unsigned char ip[4]);

// What dump_routes is built on. neighbors.c reads the neighbor table,
// which comes the same way, with these too.

/// Linux: send one netlink request and collect all the kernel answers.
/// Returns as dump_routes does.
int ask_netlink(const void *request, size_t request_len, unsigned char **out,
                size_t *out_len);

/// macOS: the sysctl dump of the routes that have any of `flags`
/// (RTF_*). Returns as dump_routes does.
int dump_routes_with(int flags, unsigned char **out, size_t *out_len);

void free_dump(unsigned char *ptr);

#endif
