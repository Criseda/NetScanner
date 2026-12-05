#ifndef RESOLVER_H
#define RESOLVER_H

#include <stddef.h>

/// Resolve an IPv4 address (4 bytes, network order) to its reverse DNS
/// PTR name: getnameinfo() on Linux and macOS, a DNS-only DnsQuery_A on
/// Windows (see resolver.c). Needs no privileges: it asks the system's
/// configured resolver.
/// Returns 0 on success with a null-terminated hostname in out_buf, -1 on failure.
int resolve_ptr(const unsigned char ip[4], char *out_buf, size_t out_len);

/// One request of udp_exchange_all: `req` goes to the host's `port`,
/// and its reply, if any, lands in `resp`.
typedef struct {
  const unsigned char *req;
  size_t req_len;
  unsigned char *resp;
  size_t cap;
  /// Set by udp_exchange_all: the reply's length, or -1 for none.
  int resp_len;
  unsigned short port;
} ns_udp_exchange;

/// Most requests one udp_exchange_all call takes: as many sockets as
/// one ns_wait_any call watches (NS_WAIT_MAX in ns_socket.h).
#define UDP_EXCHANGE_MAX 8

/// Send each of `xs` (at most UDP_EXCHANGE_MAX) to its port on `ip` (4 bytes,
/// network order) at once, and wait up to timeout_ms for their replies.
/// Returns as soon as every request has its reply or was refused (an
/// ICMP port unreachable), so a host with neither service costs a round
/// trip, not the whole wait. Used for the per-host name queries
/// (NetBIOS, unicast mDNS), whose packets src/core/resolver.zig and
/// src/core/multicast.zig build and parse.
void udp_exchange_all(const unsigned char ip[4], ns_udp_exchange *xs, int count,
                      int timeout_ms);

#ifdef _WIN32
/// Windows only: ask SendARP (iphlpapi) for the MAC of `ip` (4 bytes,
/// network order). Needs no privileges. It sends a real ARP request
/// even when the address is already in the table: for a host that had
/// left, its entry still Stale, it failed after about 3s and the entry
/// went Unreachable, while live hosts answered in milliseconds. So a MAC
/// from here is proof the host is there now. ns asks it for the
/// machine's own address, which is never in its own table, and for
/// table entries whose host drops pings.
/// Returns 0 with the MAC in out_mac, -1 on failure.
int get_mac_sendarp(const unsigned char ip[4], unsigned char out_mac[6]);
#endif

#endif
