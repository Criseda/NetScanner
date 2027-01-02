#include "routes.h"

#include <stdlib.h>
#include <string.h>

void free_dump(unsigned char *ptr) { free(ptr); }

/// The longest prefix that is still a default route: 0.0.0.0/0, or one
/// half of it (see takes_default_route).
#define DEFAULT_PREFIX_MAX 1

// ---------------------------------------------------------------------------
// Windows: the IP Helper API.
// ---------------------------------------------------------------------------

#ifdef _WIN32
#include <WinSock2.h>
#include <ws2tcpip.h>
#include <Windows.h>
#include <iphlpapi.h>

/// Whether the interface of `route` is connected now. A route typed in
/// by hand outlives its network: without this, the router set for a
/// Wi-Fi that is off could name a device of the wired network instead.
static int is_connected(const MIB_IPFORWARD_ROW2 *route) {
  MIB_IPINTERFACE_ROW iface;
  InitializeIpInterfaceEntry(&iface);
  iface.Family = AF_INET;
  iface.InterfaceLuid = route->InterfaceLuid;
  return GetIpInterfaceEntry(&iface) == NO_ERROR && iface.Connected;
}

size_t list_default_routes(ns_default_route *out, size_t cap) {
  PMIB_IPFORWARD_TABLE2 table = NULL;
  if (GetIpForwardTable2(AF_INET, &table) != NO_ERROR) return 0;
  size_t count = 0;
  for (ULONG i = 0; i < table->NumEntries && count < cap; i++) {
    const MIB_IPFORWARD_ROW2 *route = &table->Table[i];
    // A VPN that splits the default route in two (0.0.0.0/1 and
    // 128.0.0.0/1) leaves the network's own one in place.
    if (route->DestinationPrefix.PrefixLength != 0) continue;
    if (route->NextHop.si_family != AF_INET || !is_connected(route)) continue;
    memcpy(out[count].router, &route->NextHop.Ipv4.sin_addr, 4);
    out[count].interface_index = route->InterfaceIndex;
    // Windows adds the interface's own metric, the same for all of these.
    out[count].metric = route->Metric;
    count++;
  }
  FreeMibTable(table);
  return count;
}

int interface_to(const unsigned char ip[4], unsigned int *interface_index) {
  IPAddr address;
  DWORD index;
  memcpy(&address, ip, 4);
  if (GetBestInterface(address, &index) != NO_ERROR) return -1;
  *interface_index = index;
  return 0;
}

int takes_default_route(const unsigned char ip[4]) {
  SOCKADDR_INET destination;
  SOCKADDR_INET source;
  MIB_IPFORWARD_ROW2 route;
  memset(&destination, 0, sizeof(destination));
  destination.Ipv4.sin_family = AF_INET;
  memcpy(&destination.Ipv4.sin_addr, ip, 4);
  const DWORD error = GetBestRoute2(NULL, 0, NULL, &destination, 0, &route, &source);
  if (error == ERROR_NETWORK_UNREACHABLE) return 1;
  if (error != NO_ERROR) return -1;
  return route.DestinationPrefix.PrefixLength <= DEFAULT_PREFIX_MAX;
}
#endif

// ---------------------------------------------------------------------------
// Linux: netlink.
// ---------------------------------------------------------------------------

#ifdef __linux__
#include <errno.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

// What default_route.zig takes for granted when it reads the dump.
_Static_assert(sizeof(struct nlmsghdr) == 16, "nlmsghdr changed size");
_Static_assert(sizeof(struct rtmsg) == 12 && offsetof(struct rtmsg, rtm_table) == 4 &&
                   offsetof(struct rtmsg, rtm_type) == 7 &&
                   offsetof(struct rtmsg, rtm_flags) == 8,
               "rtmsg changed");
_Static_assert(sizeof(struct rtnexthop) == 8 && offsetof(struct rtnexthop, rtnh_flags) == 2 &&
                   offsetof(struct rtnexthop, rtnh_ifindex) == 4,
               "rtnexthop changed");
_Static_assert(RTM_NEWROUTE == 24 && RT_TABLE_MAIN == 254 && RTN_UNICAST == 1 &&
                   RTA_OIF == 4 && RTA_GATEWAY == 5 && RTA_PRIORITY == 6 &&
                   RTA_MULTIPATH == 9 && RTNH_F_DEAD == 1 &&
                   RTNH_F_LINKDOWN == 16,
               "route numbers changed");

/// Whether the datagram ends the answer: 1 when it does, 0 when more
/// follows, -1 when the kernel refused.
static int netlink_ends(const void *datagram, int len) {
  const struct nlmsghdr *nh = (const struct nlmsghdr *)datagram;
  for (; NLMSG_OK(nh, len); nh = NLMSG_NEXT(nh, len)) {
    if (nh->nlmsg_type == NLMSG_ERROR) return -1;
    // A question about one thing has one message as its answer, which
    // says that it is not one of many.
    if (nh->nlmsg_type == NLMSG_DONE || !(nh->nlmsg_flags & NLM_F_MULTI)) return 1;
  }
  return 0;
}

int ask_netlink(const void *request, size_t request_len, unsigned char **out,
                size_t *out_len) {
  int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_ROUTE);
  if (fd < 0) return -1;
  // The kernel answers at once; the timeout only guards against one
  // that never ends its answer.
  struct timeval tv = {.tv_sec = 2, .tv_usec = 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
  struct sockaddr_nl kernel;
  memset(&kernel, 0, sizeof(kernel));
  kernel.nl_family = AF_NETLINK;
  if (sendto(fd, request, request_len, 0, (struct sockaddr *)&kernel, sizeof(kernel)) < 0) {
    close(fd);
    return -1;
  }

  // 32 KiB is the most the kernel puts in one datagram of a dump.
  const size_t datagram_max = 32768;
  unsigned char *answer = NULL;
  size_t len = 0;
  size_t cap = 0;
  int ended = 0;
  while (!ended) {
    if (cap - len < datagram_max) {
      cap = cap * 2 + datagram_max;
      unsigned char *grown = (unsigned char *)realloc(answer, cap);
      if (!grown) {
        ended = -1;
        break;
      }
      answer = grown;
    }
    ssize_t n = recv(fd, answer + len, datagram_max, 0);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) {
      ended = -1;
      break;
    }
    ended = netlink_ends(answer + len, (int)n);
    // Datagrams follow each other as messages do, on a 4-byte boundary.
    len += NLMSG_ALIGN((size_t)n);
  }
  close(fd);
  if (ended < 0) {
    free(answer);
    return -1;
  }
  *out = answer;
  *out_len = len;
  return 0;
}

int dump_routes(unsigned char **out, size_t *out_len) {
  struct {
    struct nlmsghdr nh;
    struct rtmsg rtm;
  } request;
  memset(&request, 0, sizeof(request));
  request.nh.nlmsg_len = NLMSG_LENGTH(sizeof(struct rtmsg));
  request.nh.nlmsg_type = RTM_GETROUTE;
  request.nh.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
  request.nh.nlmsg_seq = 1;
  request.rtm.rtm_family = AF_INET;
  return ask_netlink(&request, request.nh.nlmsg_len, out, out_len);
}

/// Ask the kernel for the route to `ip`. Returns 0 and the answer, which
/// the caller frees, with a whole RTM_NEWROUTE in it, or -1.
static int ask_route(const unsigned char ip[4], unsigned flags, unsigned char **answer,
                     size_t *answer_len) {
  struct {
    struct nlmsghdr nh;
    struct rtmsg rtm;
    struct rtattr attr;
    unsigned char ip[4];
  } request;
  memset(&request, 0, sizeof(request));
  request.nh.nlmsg_len = sizeof(request);
  request.nh.nlmsg_type = RTM_GETROUTE;
  request.nh.nlmsg_flags = NLM_F_REQUEST;
  request.nh.nlmsg_seq = 1;
  request.rtm.rtm_family = AF_INET;
  request.rtm.rtm_dst_len = 32;
  request.rtm.rtm_flags = flags;
  request.attr.rta_type = RTA_DST;
  request.attr.rta_len = RTA_LENGTH(4);
  memcpy(request.ip, ip, 4);

  if (ask_netlink(&request, sizeof(request), answer, answer_len) != 0) return -1;
  const struct nlmsghdr *nh = (const struct nlmsghdr *)*answer;
  if (NLMSG_OK(nh, (unsigned)*answer_len) && nh->nlmsg_type == RTM_NEWROUTE) return 0;
  free(*answer);
  return -1;
}

int interface_to(const unsigned char ip[4], unsigned int *interface_index) {
  unsigned char *answer = NULL;
  size_t answer_len = 0;
  if (ask_route(ip, 0, &answer, &answer_len) != 0) return -1;
  int result = -1;
  const struct nlmsghdr *nh = (const struct nlmsghdr *)answer;
  const struct rtmsg *rtm = (const struct rtmsg *)NLMSG_DATA(nh);
  int attr_len = (int)RTM_PAYLOAD(nh);
  for (const struct rtattr *rta = RTM_RTA(rtm); RTA_OK(rta, attr_len);
       rta = RTA_NEXT(rta, attr_len)) {
    if (rta->rta_type != RTA_OIF || RTA_PAYLOAD(rta) != 4) continue;
    memcpy(interface_index, RTA_DATA(rta), 4);
    result = 0;
  }
  free(answer);
  return result;
}

int takes_default_route(const unsigned char ip[4]) {
  // Asks for the entry of the table. Otherwise, and from a kernel before
  // 4.13, the answer is about the one address, as if it had a route of
  // its own. "No route" is an error like any other here, so not known.
  unsigned char *answer = NULL;
  size_t answer_len = 0;
  if (ask_route(ip, RTM_F_FIB_MATCH, &answer, &answer_len) != 0) return -1;
  const struct rtmsg *rtm =
      (const struct rtmsg *)NLMSG_DATA((const struct nlmsghdr *)answer);
  const int result = rtm->rtm_dst_len <= DEFAULT_PREFIX_MAX;
  free(answer);
  return result;
}
#endif

// ---------------------------------------------------------------------------
// macOS: sysctl for the table, a routing socket for one route.
// ---------------------------------------------------------------------------

#ifdef __APPLE__
#include <errno.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <unistd.h>

// What default_route.zig takes for granted when it reads the dump.
_Static_assert(sizeof(struct rt_msghdr) == 92, "rt_msghdr changed size");
_Static_assert(offsetof(struct rt_msghdr, rtm_index) == 4 &&
                   offsetof(struct rt_msghdr, rtm_flags) == 8 &&
                   offsetof(struct rt_msghdr, rtm_addrs) == 12,
               "rt_msghdr changed");
_Static_assert(RTF_UP == 0x1 && RTF_GATEWAY == 0x2 && RTF_REJECT == 0x8 &&
                   RTF_BLACKHOLE == 0x1000,
               "route flags changed");
_Static_assert(RTA_DST == 1 && RTA_GATEWAY == 2 && RTA_NETMASK == 4,
               "route addresses changed");

int dump_routes_with(int flags, unsigned char **out, size_t *out_len) {
  int mib[6] = {CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, flags};

  // The table can grow between sizing and reading, so retry with slack.
  unsigned char *raw = NULL;
  for (int attempt = 0; attempt < 3; attempt++) {
    size_t needed = 0;
    if (sysctl(mib, 6, NULL, &needed, NULL, 0) < 0) break;
    size_t len = needed + needed / 2 + sizeof(struct rt_msghdr);
    free(raw);
    raw = (unsigned char *)malloc(len);
    if (!raw) return -1;
    if (sysctl(mib, 6, raw, &len, NULL, 0) == 0) {
      *out = raw;
      *out_len = len;
      return 0;
    }
    if (errno != ENOMEM) break;
  }
  free(raw);
  return -1;
}

int dump_routes(unsigned char **out, size_t *out_len) {
  return dump_routes_with(RTF_GATEWAY, out, out_len);
}

/// The answer to the question for the route to one address. The addresses
/// follow the header.
typedef union {
  struct rt_msghdr rtm;
  char bytes[1024];
} route_answer;

/// Ask the kernel for the route to `ip`. Returns 0 when it answered, be it
/// with an error in `answer->rtm.rtm_errno`, or -1.
static int ask_route(const unsigned char ip[4], route_answer *answer) {
  int fd = socket(PF_ROUTE, SOCK_RAW, AF_INET);
  if (fd < 0) return -1;
  // The answer is there as soon as the request is written. This only
  // guards against one that never comes.
  struct timeval tv = {.tv_sec = 0, .tv_usec = 100 * 1000};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

  struct {
    struct rt_msghdr rtm;
    struct sockaddr_in destination;
    struct sockaddr_dl interface;
  } request;
  memset(&request, 0, sizeof(request));
  request.rtm.rtm_msglen = sizeof(request);
  request.rtm.rtm_version = RTM_VERSION;
  request.rtm.rtm_type = RTM_GET;
  request.rtm.rtm_seq = 1;
  // The kernel only names the interface when its address is asked for.
  request.rtm.rtm_addrs = RTA_DST | RTA_IFP;
  request.destination.sin_len = sizeof(request.destination);
  request.destination.sin_family = AF_INET;
  memcpy(&request.destination.sin_addr, ip, 4);
  request.interface.sdl_len = sizeof(request.interface);
  request.interface.sdl_family = AF_LINK;

  int result = -1;
  if (write(fd, &request, sizeof(request)) == (ssize_t)sizeof(request)) {
    // Every routing socket also hears of changes to the table and of
    // other programs' questions, so look for the answer to this one.
    for (int tries = 0; tries < 64; tries++) {
      ssize_t n = read(fd, answer, sizeof(*answer));
      if (n < 0 && errno == EINTR) continue;
      if (n <= 0) break;
      if (n < (ssize_t)sizeof(answer->rtm) || answer->rtm.rtm_type != RTM_GET ||
          answer->rtm.rtm_pid != getpid() || answer->rtm.rtm_seq != 1)
        continue;
      result = 0;
      break;
    }
  }
  close(fd);
  return result;
}

int interface_to(const unsigned char ip[4], unsigned int *interface_index) {
  route_answer answer;
  if (ask_route(ip, &answer) != 0) return -1;
  if (answer.rtm.rtm_errno != 0 || answer.rtm.rtm_index == 0) return -1;
  *interface_index = answer.rtm.rtm_index;
  return 0;
}

int takes_default_route(const unsigned char ip[4]) {
  route_answer answer;
  if (ask_route(ip, &answer) != 0) return -1;
  // An address that was just used has a copy of its route, for it alone.
  // So ask for the address next to it, which mostly takes the same one.
  if (answer.rtm.rtm_errno == 0 && (answer.rtm.rtm_flags & RTF_WASCLONED)) {
    // Without a router, the address is on a network of this computer.
    if (!(answer.rtm.rtm_flags & RTF_GATEWAY)) return 0;
    const unsigned char next[4] = {ip[0], ip[1], ip[2], ip[3] ^ 1};
    if (ask_route(next, &answer) != 0) return -1;
    if (answer.rtm.rtm_errno == 0 && (answer.rtm.rtm_flags & RTF_WASCLONED)) return -1;
  }
  if (answer.rtm.rtm_errno == ESRCH) return 1;
  if (answer.rtm.rtm_errno != 0) return -1;
  if (answer.rtm.rtm_flags & RTF_HOST) return 0;
  // The destination comes first. That of a default route, or of the lower
  // half of one, is 0.0.0.0, and that of the upper half 128.0.0.0. No
  // other network starts at either.
  struct sockaddr_in destination;
  if (!(answer.rtm.rtm_addrs & RTA_DST) ||
      answer.rtm.rtm_msglen < sizeof(answer.rtm) + sizeof(destination))
    return -1;
  memcpy(&destination, answer.bytes + sizeof(answer.rtm), sizeof(destination));
  if (destination.sin_family != AF_INET) return -1;
  const uint32_t network = ntohl(destination.sin_addr.s_addr);
  return network == 0 || network == 0x80000000u;
}
#endif
