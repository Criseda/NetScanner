#ifndef ICMP_PING_H
#define ICMP_PING_H

#include <stddef.h>
#include <stdint.h>

// What icmp_ping_sweep returns.
typedef enum {
  // The sweep ran; every host was reported, unless the caller asked it
  // to stop or abandon (see stop_requested).
  ICMP_PING_DONE = 0,
  // In-process pinging is not allowed here (Linux: the user's group is
  // outside net.ipv4.ping_group_range), or not now (out of handles or
  // descriptors). Nothing was sent or reported; on Linux the caller
  // falls back to ping(1).
  ICMP_PING_UNAVAILABLE = 1,
  ICMP_PING_NO_MEMORY = 2, // Nothing was sent or reported.
} icmp_ping_result;

// How the sweep reports, called on the sweeping thread only.
typedef struct {
  void *ctx;
  // Host `index` answered (1) or did not (0). Called at most once per
  // host: for every host the sweep got to, unless it was abandoned.
  void (*pinged)(void *ctx, size_t index, int answered);
  // Asked between steps of the sweep, at least every few milliseconds:
  // one of the values below.
  int (*stop_requested)(void *ctx);
} icmp_ping_observer;

// What stop_requested returns.
enum {
  ICMP_PING_GO_ON = 0,
  // No new echoes go out; the ones in flight are waited for (at most
  // timeout_ms), so the hosts that answered are still reported.
  ICMP_PING_STOP = 1,
  // Return now, without waiting for the echoes in flight: their hosts
  // are never reported. For a caller that no longer needs the answers.
  // Linux and macOS only; Windows treats it as ICMP_PING_STOP, because
  // IcmpSendEcho2 writes each reply into its buffer until that echo
  // ends.
  ICMP_PING_ABANDON = 2,
};

// Send one ICMP echo request to each of ips[0..count) from inside the
// process, at most max_in_flight unanswered at a time, and report which
// hosts sent back an echo reply within timeout_ms. Each ip is four
// bytes in network order (as written, 192.168.1.1 is {192,168,1,1}).
//
// No privileges needed: Windows uses IcmpSendEcho2, Linux and macOS
// unprivileged datagram ICMP sockets. Only an echo reply from the host
// itself counts; "destination unreachable" from a router never does.
icmp_ping_result icmp_ping_sweep(const uint8_t (*ips)[4], size_t count,
                                 int timeout_ms, size_t max_in_flight,
                                 const icmp_ping_observer *observer);

#endif
