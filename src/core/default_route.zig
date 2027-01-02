//! The routers this computer sends its traffic to, from the operating
//! system's routing table. Most routers say nothing that tells them from
//! any other device, so for most networks this is what finds the router.
//!
//! Reading the table sends nothing and needs no privileges. It names a
//! router, it does not prove one is there: the scan only looks up hosts
//! it has found (scanner.markRouters). A table that is empty or cannot be
//! read, as macOS may do to a child of an ad-hoc signed app, means "not
//! known", which is no error.
//!
//! Every default route counts, not just the one in use. A VPN takes over
//! the default route, but the network's own one stays in the table
//! behind it, and its router is the one a scan of that network can find.
//! Of several on one interface only the best counts: a route left over
//! from an old setup may lead to an address that is a printer's by now.
//!
//! Two networks can use the same addresses, and then the router of one
//! may have the address of any device on the other. A scan reaches only
//! one of the two, so a router counts only when its address is reached
//! through the interface of its own route.

const std = @import("std");
const builtin = @import("builtin");
const bindings = @import("bindings");

/// More default routes than a computer has: one per network it is on.
pub const max_routers = 16;

/// A default route through a router, on the interface with this index.
/// The lowest metric is the best. macOS has none, so there all are equal.
pub const Route = struct { router: [4]u8, interface: u32, metric: u32 = 0 };

/// The router of the best default route of each interface, in `buf`, if
/// a packet to its address would take that interface. Routes that are
/// equally good share the traffic, and all count.
pub fn routers(buf: *[max_routers][4]u8) []const [4]u8 {
    var found: Routes = .{};
    switch (builtin.os.tag) {
        .windows => {
            var rows: [max_routers]bindings.DefaultRoute = undefined;
            for (bindings.listDefaultRoutes(&rows)) |row| {
                found.add(.{ .router = row.router, .interface = row.interface_index, .metric = row.metric });
            }
        },
        .linux, .macos => {
            const dump = bindings.dumpRoutes() orelse return &.{};
            defer dump.deinit();
            const parse = if (builtin.os.tag == .linux) parseNetlink else parseSysctl;
            parse(dump.bytes, &found);
        },
        else => {},
    }
    return reached(found.items(), bindings.interfaceTo, buf);
}

/// The routers of those `routes` that are the best of their interface,
/// and whose router's address is reached through it. `interfaceTo` says which that
/// is, or null when it is not known, which a router does not pass.
pub fn reached(routes: []const Route, interfaceTo: *const fn (ip: [4]u8) ?u32, buf: *[max_routers][4]u8) []const [4]u8 {
    var len: usize = 0;
    for (routes) |route| {
        const interface = interfaceTo(route.router) orelse continue;
        if (interface != route.interface or !isBest(route, routes)) continue;
        buf[len] = route.router;
        len += 1;
    }
    return buf[0..len];
}

fn isBest(route: Route, routes: []const Route) bool {
    for (routes) |other| {
        if (other.interface == route.interface and other.metric < route.metric) return false;
    }
    return true;
}

/// The routes found so far; any past the end of `buf` are dropped.
pub const Routes = struct {
    buf: [max_routers]Route = undefined,
    len: usize = 0,

    /// 0.0.0.0 is how Windows writes a route without a router, such as a
    /// VPN's.
    fn add(self: *Routes, route: Route) void {
        const first = route.router[0];
        if (first == 0 or first == 127 or first >= 224) return;
        if (self.len == self.buf.len) return;
        self.buf[self.len] = route;
        self.len += 1;
    }

    pub fn items(self: *const Routes) []const Route {
        return self.buf[0..self.len];
    }
};

/// Linux: a netlink route dump, one nlmsghdr after another, each with an
/// rtmsg and its attributes behind it. routes.c checks the sizes, offsets
/// and numbers used here and in parseSysctl against the system's headers,
/// so both can be tested on any system.
pub fn parseNetlink(dump: []const u8, found: *Routes) void {
    const header_len = 16;
    const attributes_at = header_len + 12;
    const new_route = 24;
    const af_inet = 2;
    const main_table = 254;
    const unicast = 1;

    var rest = dump;
    while (rest.len >= header_len) {
        const len = std.mem.readInt(u32, rest[0..4], .native);
        // Nothing after a bad length can be trusted to be a route.
        if (len < header_len or len > rest.len) return;
        const message = rest[0..len];
        rest = rest[@min(std.mem.alignForward(usize, len, 4), rest.len)..];

        if (std.mem.readInt(u16, message[4..6], .native) != new_route) continue;
        if (message.len < attributes_at) continue;
        const rtmsg = message[header_len..attributes_at];
        // rtmsg[1] is the length of the prefix. Half a default route, as
        // VPNs add, has 1 there. Routes that refuse are not unicast.
        if (rtmsg[0] != af_inet or rtmsg[1] != 0 or rtmsg[7] != unicast) continue;
        // The other tables are for traffic picked out by rules, and their
        // metrics say nothing beside the main one's.
        if (rtmsg[4] != main_table) continue;

        const attributes = message[attributes_at..];
        // A route without a metric has the best one, 0.
        const metric = number(attribute(attributes, .priority)) orelse 0;
        if (attribute(attributes, .multipath)) |hops| {
            addNextHops(hops, metric, found);
        } else if (number(attribute(attributes, .oif))) |interface| {
            const flags = std.mem.readInt(u32, rtmsg[8..12], .native);
            addHop(flags, interface, attributes, metric, found);
        }
    }
}

/// Add the routers of a route that shares its traffic between several:
/// next hops back to back, each with its length, flags, weight and
/// interface, and then attributes of its own.
fn addNextHops(hops: []const u8, metric: u32, found: *Routes) void {
    const header_len = 8;
    var rest = hops;
    while (rest.len >= header_len) {
        const len = std.mem.readInt(u16, rest[0..2], .native);
        if (len < header_len or len > rest.len) return;
        addHop(rest[2], std.mem.readInt(u32, rest[4..8], .native), rest[header_len..len], metric, found);
        rest = rest[@min(std.mem.alignForward(usize, len, 4), rest.len)..];
    }
}

fn addHop(flags: u32, interface: u32, attributes: []const u8, metric: u32, found: *Routes) void {
    // The interface is off, or has no link: the cable is out, say. Linux
    // keeps its routes, and uses them for lookups too.
    const dead = 1;
    const linkdown = 16;
    if (flags & (dead | linkdown) != 0) return;
    const router = attribute(attributes, .gateway) orelse return;
    if (router.len == 4) found.add(.{ .router = router[0..4].*, .interface = interface, .metric = metric });
}

const Attribute = enum(u16) { oif = 4, gateway = 5, priority = 6, multipath = 9 };

/// The value of an attribute that holds a number.
fn number(value: ?[]const u8) ?u32 {
    const bytes = value orelse return null;
    return if (bytes.len == 4) std.mem.readInt(u32, bytes[0..4], .native) else null;
}

/// The value of an attribute, or null when it is not there. Each has its
/// length and type before it, and is padded to four bytes.
fn attribute(attributes: []const u8, wanted: Attribute) ?[]const u8 {
    const header_len = 4;
    var rest = attributes;
    while (rest.len >= header_len) {
        const len = std.mem.readInt(u16, rest[0..2], .native);
        if (len < header_len or len > rest.len) return null;
        if (std.mem.readInt(u16, rest[2..4], .native) == @backingInt(wanted)) return rest[header_len..len];
        rest = rest[@min(std.mem.alignForward(usize, len, 4), rest.len)..];
    }
    return null;
}

/// macOS: the sysctl route dump, one rt_msghdr after another, each with
/// its addresses behind it.
pub fn parseSysctl(dump: []const u8, found: *Routes) void {
    const header_len = 92;
    const up = 0x1;
    const gateway = 0x2;
    const reject = 0x8;
    const blackhole = 0x1000;
    const af_inet = 2;

    var rest = dump;
    while (rest.len >= header_len) {
        const len = std.mem.readInt(u16, rest[0..2], .native);
        if (len < header_len or len > rest.len) return;
        const message = rest[0..len];
        rest = rest[len..];

        const interface = std.mem.readInt(u16, message[4..6], .native);
        const flags = std.mem.readInt(u32, message[8..12], .native);
        if (flags & (up | gateway) != up | gateway or flags & (reject | blackhole) != 0) continue;
        // Destination, gateway and mask come first, in this order.
        const present = std.mem.readInt(u32, message[12..16], .native);
        if (present & 3 != 3) continue;
        var addresses = message[header_len..];
        const destination = nextSockaddr(&addresses) orelse continue;
        const router = nextSockaddr(&addresses) orelse continue;
        const mask = if (present & 4 != 0) nextSockaddr(&addresses) orelse continue else "";
        // No mask, or an empty one, is the default route's; a longer one
        // is half a default route, as VPNs add.
        if (!isZero(ipv4Bytes(destination)) or !isZero(ipv4Bytes(mask))) continue;
        if (router.len < 8 or router[1] != af_inet) continue;
        found.add(.{ .router = router[4..8].*, .interface = interface });
    }
}

/// Take the next sockaddr off `rest`: its first byte is its length, and
/// it is padded to four bytes. Null when the message ends inside it.
fn nextSockaddr(rest: *[]const u8) ?[]const u8 {
    if (rest.len == 0) return null;
    const len = rest.*[0];
    const padded = @max(4, std.mem.alignForward(usize, len, 4));
    if (padded > rest.len) return null;
    defer rest.* = rest.*[padded..];
    return rest.*[0..len];
}

/// The address in a sockaddr_in, which the kernel cuts short when it
/// ends in zeros: a mask of 128.0.0.0 has one byte here, and 0.0.0.0
/// none.
fn ipv4Bytes(sockaddr: []const u8) []const u8 {
    return sockaddr[@min(4, sockaddr.len)..@min(8, sockaddr.len)];
}

fn isZero(bytes: []const u8) bool {
    return std.mem.allEqual(u8, bytes, 0);
}
