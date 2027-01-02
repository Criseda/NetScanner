//! Zig wrappers for the C helpers in src/c. Their declarations are not
//! written out here: `c` is translated from their own headers
//! (src/c/c_api.h, by build.zig), so a change on the C side changes
//! the Zig types with it instead of corrupting data at run time.

/// The C helpers, as translate-c renders their headers.
pub const c = @import("c");

const std = @import("std");
const builtin = @import("builtin");

/// Windows: the MAC of `ip` from a real ARP request (SendARP; see
/// resolver.h), or null when nobody answered. Always null elsewhere,
/// where nothing unprivileged can send one.
pub fn getMacSendArp(ip: [4]u8) ?[6]u8 {
    if (comptime builtin.os.tag != .windows) {
        return null;
    } else {
        var mac: [6]u8 = undefined;
        if (c.get_mac_sendarp(&ip, &mac) != 0) return null;
        return mac;
    }
}

/// How sure the kernel is that a neighbor is there right now.
pub const NeighborState = enum {
    /// Confirmed within the last few seconds: proof enough on its own.
    reachable,
    /// Resolved at some point, maybe long ago: still needs a ping.
    stale,
};

pub const Neighbor = struct {
    ip: [4]u8,
    mac: ?[6]u8,
    state: NeighborState,

    /// Whether the row names a real host: not 0.0.0.0/8, multicast or
    /// limited broadcast (224 and up), nor the broadcast MAC (Windows
    /// lists each subnet's broadcast address as a permanent
    /// ff-ff-ff-ff-ff-ff row). The kernel's table and the parent
    /// process's (neighbor_table.zig) both keep only these.
    pub fn isHost(self: Neighbor) bool {
        if (self.ip[0] == 0 or self.ip[0] >= 224) return false;
        const mac = self.mac orelse return true;
        const broadcast: [6]u8 = @splat(0xff);
        return !std.mem.eql(u8, &mac, &broadcast);
    }
};

/// Read the kernel's IPv4 neighbor (ARP) table natively, owned by
/// `allocator`: netlink on Linux, GetIpNetTable2 on Windows, sysctl on
/// macOS (see neighbors.h). Dead entries and rows that are no host
/// (Neighbor.isHost) are left out. Null on failure. An empty table on
/// macOS 27 usually means the binary is not codesigned with a real
/// identifier.
pub fn dumpNeighbors(allocator: std.mem.Allocator) ?[]Neighbor {
    var rows: [*c]c.ns_neighbor = null;
    var count: usize = 0;
    if (c.dump_neighbors(&rows, &count) != 0) return null;
    defer c.free_neighbors(rows);
    // An empty table comes back as a null pointer, which even a
    // zero-length slice may not be taken from.
    if (rows == null) return allocator.alloc(Neighbor, 0) catch null;
    var neighbors: std.ArrayList(Neighbor) = std.ArrayList(Neighbor).initCapacity(allocator, count) catch return null;
    for (rows[0..count]) |row| {
        const neighbor: Neighbor = .{
            .ip = row.ip,
            .mac = if (row.has_mac != 0) row.mac else null,
            .state = if (row.state == c.NS_NEIGH_REACHABLE) .reachable else .stale,
        };
        if (neighbor.isHost()) neighbors.appendAssumeCapacity(neighbor);
    }
    return neighbors.toOwnedSlice(allocator) catch {
        neighbors.deinit(allocator);
        return null;
    };
}

/// A default route: its router and its interface (see routes.h).
pub const DefaultRoute = c.ns_default_route;

/// Windows: the default routes, in `buf` (see routes.h).
pub fn listDefaultRoutes(buf: []DefaultRoute) []DefaultRoute {
    return buf[0..c.list_default_routes(buf.ptr, buf.len)];
}

/// Linux and macOS: the routing table as the kernel lays it out (see
/// routes.h). Null when it cannot be read; RouteDump.deinit frees it.
pub fn dumpRoutes() ?RouteDump {
    var raw: [*c]u8 = null;
    var len: usize = 0;
    if (c.dump_routes(&raw, &len) != 0 or raw == null) return null;
    return .{ .bytes = raw[0..len] };
}

pub const RouteDump = struct {
    bytes: []u8,

    pub fn deinit(self: RouteDump) void {
        c.free_dump(self.bytes.ptr);
    }
};

/// The index of the interface a packet to `ip` would leave through now,
/// or null when none would or the system does not say. Sends nothing.
pub fn interfaceTo(ip: [4]u8) ?u32 {
    var index: c_uint = 0;
    if (c.interface_to(&ip, &index) != 0) return null;
    return index;
}

/// Whether a packet to `ip` would take a default route, or none at all,
/// rather than a route for its network. Null when the system does not say.
pub fn takesDefaultRoute(ip: [4]u8) ?bool {
    const takes = c.takes_default_route(&ip);
    return if (takes < 0) null else takes != 0;
}

/// The reverse DNS (PTR) name of `ip`, in `buf`, or null when it has
/// none (see resolve_ptr in resolver.h).
pub fn resolvePtr(ip: [4]u8, buf: []u8) ?[]const u8 {
    if (c.resolve_ptr(&ip, buf.ptr, buf.len) != 0) return null;
    return std.mem.sliceTo(buf, 0);
}

/// One request of udpExchangeAll: `ns_udp_exchange` from resolver.h,
/// with Zig slices in and out. Its only field is the C struct, so an
/// array of these is an array of those.
pub const UdpExchange = extern struct {
    raw: c.ns_udp_exchange,

    pub fn init(port: u16, request: []const u8, buf: []u8) UdpExchange {
        return .{ .raw = .{ .req = request.ptr, .req_len = request.len, .resp = buf.ptr, .cap = buf.len, .resp_len = -1, .port = port } };
    }

    /// The reply, or null when none came.
    pub fn reply(self: *const UdpExchange) ?[]u8 {
        if (self.raw.resp_len < 0) return null;
        return self.raw.resp[0..@intCast(self.raw.resp_len)];
    }

    comptime {
        // udpExchangeAll hands C an array of these as ns_udp_exchange.
        std.debug.assert(@sizeOf(UdpExchange) == @sizeOf(c.ns_udp_exchange));
        std.debug.assert(@alignOf(UdpExchange) == @alignOf(c.ns_udp_exchange));
    }
};

/// Most requests one udpExchangeAll call makes.
pub const UDP_EXCHANGE_MAX: usize = c.UDP_EXCHANGE_MAX;

/// Send every request in `xs` to its port on `ip` at once and wait up
/// to timeout_ms for their replies, ending early once each has a reply
/// or was refused (see udp_exchange_all in resolver.h).
pub fn udpExchangeAll(ip: [4]u8, xs: []UdpExchange, timeout_ms: c_int) void {
    std.debug.assert(xs.len <= UDP_EXCHANGE_MAX);
    c.udp_exchange_all(&ip, @ptrCast(xs.ptr), @intCast(xs.len), timeout_ms);
}

/// Most sockets one tcpProbeWait call watches.
pub const TCP_PROBE_MAX_SOCKETS: usize = c.TCP_PROBE_MAX_SOCKETS;

/// tcp_probe_result from tcp_probe.h.
pub const TcpProbe = enum { open, refused, filtered, pending, unconfirmed, no_socket, no_address };

fn toTcpProbe(raw: c.tcp_probe_result) TcpProbe {
    return switch (raw) {
        c.TCP_PROBE_OPEN => .open,
        c.TCP_PROBE_REFUSED => .refused,
        c.TCP_PROBE_PENDING => .pending,
        c.TCP_PROBE_UNCONFIRMED => .unconfirmed,
        c.TCP_PROBE_NO_SOCKET => .no_socket,
        c.TCP_PROBE_NO_ADDRESS => .no_address,
        else => .filtered,
    };
}

/// Windows: begin a non-blocking connect to ip:port. `.pending` leaves
/// the socket in `out_sock` for tcpProbeWait and tcpProbeFinish; any
/// other result is final and the socket is already closed, and
/// `.no_socket` and `.no_address` mean it never went out.
pub fn tcpProbeStart(ip: [4]u8, port: u16, timeout_ms: c_int, out_sock: *usize) TcpProbe {
    return toTcpProbe(c.tcp_probe_start(&ip, port, timeout_ms, out_sock));
}

/// Windows: wait up to wait_ms for any of `socks` to settle, marking
/// settled[i] for each that did. False on failure.
pub fn tcpProbeWait(socks: []const usize, wait_ms: c_int, settled: []u8) bool {
    std.debug.assert(socks.len <= TCP_PROBE_MAX_SOCKETS and settled.len >= socks.len);
    return c.tcp_probe_wait(socks.ptr, @intCast(socks.len), wait_ms, settled.ptr) >= 0;
}

/// Windows: a pending socket's verdict, closing it. `settled` false
/// means its deadline passed first.
pub fn tcpProbeFinish(sock: usize, settled: bool) TcpProbe {
    return toTcpProbe(c.tcp_probe_finish(sock, @intFromBool(settled)));
}

/// A UDP socket for multicast discovery (see src/c/multicast.h).
pub const MulticastSocket = struct {
    handle: c.mc_socket,

    /// This machine's address on an attached subnet overlapping
    /// first..last, or null when the range is off-link.
    pub fn localAddress(first: [4]u8, last: [4]u8) ?[4]u8 {
        var local: [4]u8 = undefined;
        if (c.mc_local_address(&first, &last, &local) != 0) return null;
        return local;
    }

    /// Null when the socket cannot be set up.
    pub fn open(local: [4]u8) ?MulticastSocket {
        const handle = c.mc_open(&local);
        if (handle == c.MC_NO_SOCKET) return null;
        return .{ .handle = handle };
    }

    pub fn send(self: MulticastSocket, ip: [4]u8, port: u16, payload: []const u8) bool {
        return c.mc_send(self.handle, &ip, port, payload.ptr, payload.len) == 0;
    }

    pub const Datagram = struct { from: [4]u8, data: []u8 };
    pub const RecvError = error{SocketFailed};

    /// One datagram within timeout_ms, or null when none came.
    pub fn recv(self: MulticastSocket, timeout_ms: c_int, buf: []u8) RecvError!?Datagram {
        var from: [4]u8 = undefined;
        const n = c.mc_recv(self.handle, timeout_ms, buf.ptr, buf.len, &from);
        if (n < 0) return error.SocketFailed;
        if (n == 0) return null;
        return .{ .from = from, .data = buf[0..@intCast(n)] };
    }

    /// Make a recv waiting on another thread return now.
    pub fn wake(self: MulticastSocket) void {
        c.mc_wake(self.handle);
    }

    pub fn close(self: MulticastSocket) void {
        c.mc_close(self.handle);
    }
};
/// How an in-process ping sweep reports back, on the sweeping thread
/// (icmp_ping_observer in icmp_ping.h).
pub const IcmpObserver = c.icmp_ping_observer;

pub const IcmpSweep = enum { done, unavailable };

/// Ping every IP from inside the process (see icmp_ping.h).
/// `.unavailable` means nothing was sent: this system does not allow
/// unprivileged ICMP sockets, or not now.
pub fn icmpPingSweep(ips: []const [4]u8, timeout_ms: c_int, max_in_flight: usize, observer: *const IcmpObserver) error{OutOfMemory}!IcmpSweep {
    // translate-c drops the const of `const uint8_t (*ips)[4]`; the
    // sweep only reads them.
    return switch (c.icmp_ping_sweep(@constCast(ips.ptr), ips.len, timeout_ms, max_in_flight, observer)) {
        c.ICMP_PING_DONE => .done,
        c.ICMP_PING_UNAVAILABLE => .unavailable,
        else => error.OutOfMemory,
    };
}
