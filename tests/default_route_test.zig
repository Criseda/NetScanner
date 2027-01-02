const std = @import("std");
const builtin = @import("builtin");
const core = @import("core");
const bindings = @import("bindings");
const default_route = core.default_route;
const Route = default_route.Route;
const Routes = default_route.Routes;
const HostDetail = core.events.HostDetail;

/// The bytes of the integer `value`, as the kernel writes them.
fn int(comptime T: type, comptime value: T) [@sizeOf(T)]u8 {
    return @bitCast(value);
}

/// A netlink attribute of four bytes: an address or an interface.
fn attr(comptime kind: u16, comptime value: [4]u8) [8]u8 {
    return int(u16, 8) ++ int(u16, kind) ++ value;
}

const oif = 4;
const gateway = 5;
const priority = 6;
const linkdown = 16;

const Rtmsg = struct { message: u16 = 24, family: u8 = 2, prefix: u8 = 0, table: u8 = 254, kind: u8 = 1, flags: u32 = 0 };

/// A route as Linux dumps it: nlmsghdr, rtmsg, then the attributes.
fn linuxRoute(comptime rtmsg: Rtmsg, comptime attributes: []const u8) [28 + attributes.len]u8 {
    return int(u32, 28 + attributes.len) ++ int(u16, rtmsg.message) ++ int(u16, 2) ++ int(u32, 1) ++ int(u32, 0) ++
        [8]u8{ rtmsg.family, rtmsg.prefix, 0, 0, rtmsg.table, 3, 0, rtmsg.kind } ++ int(u32, rtmsg.flags) ++
        attributes[0..attributes.len].*;
}

const linux_hop = attr(gateway, .{ 192, 168, 1, 1 }) ++ attr(oif, int(u32, 2));
const linux_home = linuxRoute(.{}, &linux_hop);

fn expectRoutes(comptime parse: fn ([]const u8, *Routes) void, expected: []const Route, dump: []const u8) !void {
    var found: Routes = .{};
    parse(dump, &found);
    try std.testing.expectEqualSlices(Route, expected, found.items());
}

fn expectLinux(expected: []const Route, dump: []const u8) !void {
    try expectRoutes(default_route.parseNetlink, expected, dump);
}

/// Cut anywhere, two routes in a row give the whole ones before the cut.
/// Noise in them must not be read out of bounds; what it yields is no
/// matter.
fn expectSurvivesDamage(comptime parse: fn ([]const u8, *Routes) void, comptime route: []const u8, expected: Route) !void {
    const two = route[0..route.len].* ++ route[0..route.len].*;
    for (0..two.len + 1) |len| {
        const whole: [2]Route = @splat(expected);
        try expectRoutes(parse, whole[0 .. len / route.len], two[0..len]);
    }
    var random = std.Random.DefaultPrng.init(117);
    for (0..5000) |_| {
        var noise = two;
        for (0..8) |_| noise[random.random().uintLessThan(usize, noise.len)] = random.random().int(u8);
        // At the end of its memory, where reading past it is caught.
        const exact = try std.testing.allocator.dupe(u8, noise[0..random.random().uintAtMost(usize, noise.len)]);
        defer std.testing.allocator.free(exact);
        var found: Routes = .{};
        parse(exact, &found);
    }
}

test "parseNetlink finds the router and interface of every default route" {
    const wifi = linuxRoute(.{}, &(attr(oif, int(u32, 3)) ++ attr(gateway, .{ 10, 0, 0, 254 })));
    // A route to another network, and the end of the dump.
    const other = linuxRoute(.{ .prefix = 8 }, &(attr(1, .{ 10, 0, 0, 0 }) ++ linux_hop));
    const done = linuxRoute(.{ .message = 3 }, "");
    try expectLinux(&.{
        .{ .router = .{ 192, 168, 1, 1 }, .interface = 2 },
        .{ .router = .{ 10, 0, 0, 254 }, .interface = 3 },
    }, &(linux_home ++ other ++ wifi ++ done));
}

test "parseNetlink: a VPN does not hide the network's router" {
    // A tunnel's route has no router, or there are two halves.
    const tunnel = linuxRoute(.{}, &attr(oif, int(u32, 9)));
    const half = linuxRoute(.{ .prefix = 1 }, &(attr(gateway, .{ 10, 8, 0, 1 }) ++ attr(oif, int(u32, 9))));
    try expectLinux(&.{.{ .router = .{ 192, 168, 1, 1 }, .interface = 2 }}, &(half ++ tunnel ++ linux_home));
}

test "parseNetlink leaves out a route whose interface has no link" {
    try expectLinux(&.{}, &linuxRoute(.{ .flags = linkdown }, &linux_hop));
    try expectLinux(&.{}, &linuxRoute(.{ .flags = 1 }, &linux_hop));
    // Any other flag says nothing of the kind (4 is onlink).
    try expectLinux(&.{.{ .router = .{ 192, 168, 1, 1 }, .interface = 2 }}, &linuxRoute(.{ .flags = 4 }, &linux_hop));
}

test "parseNetlink finds each router of a route shared between several" {
    const hop = struct {
        fn hop(comptime flags: u8, comptime interface: u32, comptime ip: [4]u8) [16]u8 {
            return int(u16, 16) ++ [2]u8{ flags, 0 } ++ int(u32, interface) ++ attr(gateway, ip);
        }
    }.hop;
    const hops = comptime hop(0, 2, .{ 192, 168, 1, 1 }) ++ hop(linkdown, 3, .{ 192, 168, 2, 1 }) ++ hop(0, 4, .{ 192, 168, 3, 1 });
    const multipath = comptime int(u16, 4 + hops.len) ++ int(u16, 9) ++ hops;
    try expectLinux(&.{
        .{ .router = .{ 192, 168, 1, 1 }, .interface = 2 },
        .{ .router = .{ 192, 168, 3, 1 }, .interface = 4 },
    }, &linuxRoute(.{}, &multipath));
    // A hop longer than what is left ends the list.
    var broken = linuxRoute(.{}, &multipath);
    broken[28 + 4 + 16] = 0xff;
    try expectLinux(&.{.{ .router = .{ 192, 168, 1, 1 }, .interface = 2 }}, &broken);
}

test "parseNetlink reads the metric, and only the main table" {
    const old = linuxRoute(.{}, &(attr(priority, int(u32, 100)) ++ linux_hop));
    // Table 52 of a VPN, and a table past 255, which reads as 252.
    const vpn = linuxRoute(.{ .table = 52 }, &linux_hop);
    const far = linuxRoute(.{ .table = 252 }, &linux_hop);
    try expectLinux(&.{
        .{ .router = .{ 192, 168, 1, 1 }, .interface = 2, .metric = 100 },
        .{ .router = .{ 192, 168, 1, 1 }, .interface = 2, .metric = 0 },
    }, &(vpn ++ far ++ old ++ linux_home));
}

test "parseNetlink skips what is no usable route" {
    try expectLinux(&.{}, "");
    // Another message, IPv6, and a route that refuses (unreachable).
    try expectLinux(&.{}, &linuxRoute(.{ .message = 20 }, &linux_hop));
    try expectLinux(&.{}, &linuxRoute(.{ .family = 10 }, &linux_hop));
    try expectLinux(&.{}, &linuxRoute(.{ .kind = 7 }, &linux_hop));
    // No interface, and an address of the wrong size.
    try expectLinux(&.{}, &linuxRoute(.{}, &attr(gateway, .{ 192, 168, 1, 1 })));
    try expectLinux(&.{}, &linuxRoute(.{}, &(int(u16, 6) ++ int(u16, gateway) ++ [4]u8{ 1, 1, 0, 0 } ++ attr(oif, int(u32, 2)))));
    // Multicast, loopback and 0.0.0.0 are no router.
    for ([_]u8{ 224, 127, 0 }) |first| {
        var route = linux_home;
        route[32] = first;
        try expectLinux(&.{}, &route);
    }
    // Lengths of nothing, and past the end.
    for ([_]u32{ 0, 1, 15, linux_home.len + 1, 0xffffffff }) |len| {
        var broken = linux_home;
        std.mem.writeInt(u32, broken[0..4], len, .native);
        try expectLinux(&.{}, &broken);
    }
    // A message too short for a route.
    try expectLinux(&.{}, &(int(u32, 20) ++ int(u16, 24) ++ @as([14]u8, @splat(0))));
}

test "parseNetlink survives a dump that is cut short or broken" {
    try expectSurvivesDamage(default_route.parseNetlink, &linux_home, .{ .router = .{ 192, 168, 1, 1 }, .interface = 2 });
}

test "more default routes than there is room for are dropped" {
    const many: [default_route.max_routers + 3][linux_home.len]u8 = @splat(linux_home);
    const full: [default_route.max_routers]Route = @splat(.{ .router = .{ 192, 168, 1, 1 }, .interface = 2 });
    try expectLinux(&full, @ptrCast(&many));
}

/// A route as macOS dumps it: a 92-byte header, then the addresses. Its
/// interface is 4.
fn macRoute(comptime flags: u32, comptime present: u32, comptime addresses: []const u8) [92 + addresses.len]u8 {
    var message: [92 + addresses.len]u8 = @splat(0);
    std.mem.writeInt(u16, message[0..2], message.len, .native);
    std.mem.writeInt(u16, message[4..6], 4, .native);
    std.mem.writeInt(u32, message[8..12], flags, .native);
    std.mem.writeInt(u32, message[12..16], present, .native);
    message[92..].* = addresses[0..addresses.len].*;
    return message;
}

/// A whole sockaddr_in.
fn inet(comptime ip: [4]u8) [16]u8 {
    return .{ 16, 2, 0, 0 } ++ ip ++ @as([8]u8, @splat(0));
}

const up_gateway = 0x3;
const all = 0x7;
const no_mask: [4]u8 = @splat(0);
const any = inet(.{ 0, 0, 0, 0 });
const home = inet(.{ 192, 168, 1, 1 });
const mac_home = macRoute(up_gateway, all, &(any ++ home ++ no_mask));

fn expectMac(expected: []const Route, dump: []const u8) !void {
    try expectRoutes(default_route.parseSysctl, expected, dump);
}

test "parseSysctl finds the router of every default route" {
    const scoped = macRoute(up_gateway | 0x1000000, all, &(any ++ inet(.{ 10, 0, 0, 254 }) ++ no_mask));
    // 10.0.0.0/8, its mask cut after the first byte and padded.
    const other = macRoute(up_gateway, all, &(inet(.{ 10, 0, 0, 0 }) ++ inet(.{ 192, 168, 1, 2 }) ++ [8]u8{ 5, 0, 0, 0, 255, 0, 0, 0 }));
    try expectMac(&.{
        .{ .router = .{ 192, 168, 1, 1 }, .interface = 4 },
        .{ .router = .{ 10, 0, 0, 254 }, .interface = 4 },
    }, &(mac_home ++ other ++ scoped));
}

test "parseSysctl: a VPN does not hide the network's router" {
    // The tunnel's default route leads to an interface (AF_LINK, 18),
    // and half a default route has the mask 128.0.0.0.
    const tunnel = macRoute(up_gateway, all, &(any ++ [8]u8{ 8, 18, 0, 0, 20, 0, 0, 0 } ++ no_mask));
    const half = macRoute(up_gateway, all, &(any ++ inet(.{ 10, 8, 0, 1 }) ++ [8]u8{ 5, 0, 0, 0, 128, 0, 0, 0 }));
    try expectMac(&.{.{ .router = .{ 192, 168, 1, 1 }, .interface = 4 }}, &(tunnel ++ half ++ mac_home));
}

test "parseSysctl skips what is no usable route" {
    try expectMac(&.{}, "");
    // Down, rejected, a black hole, and without a gateway's address.
    try expectMac(&.{}, &macRoute(0x2, all, &(any ++ home ++ no_mask)));
    try expectMac(&.{}, &macRoute(up_gateway | 0x8, all, &(any ++ home ++ no_mask)));
    try expectMac(&.{}, &macRoute(up_gateway | 0x1000, all, &(any ++ home ++ no_mask)));
    try expectMac(&.{}, &macRoute(up_gateway, 0x5, &(any ++ no_mask)));
    // The message ends inside an address, or before one it announces.
    try expectMac(&.{}, &macRoute(up_gateway, all, &(any ++ [4]u8{ 16, 2, 0, 0 })));
    try expectMac(&.{}, &macRoute(up_gateway, all, &(any ++ home)));
    // A router's address too short to hold one.
    try expectMac(&.{}, &macRoute(up_gateway, all, &(any ++ [4]u8{ 4, 2, 0, 0 } ++ no_mask)));
}

test "parseSysctl survives a dump that is cut short or broken" {
    try expectSurvivesDamage(default_route.parseSysctl, &mac_home, .{ .router = .{ 192, 168, 1, 1 }, .interface = 4 });
    // Lengths of nothing, and past the end.
    for ([_]u16{ 0, 1, 91, mac_home.len + 1, 0xffff }) |len| {
        var broken = mac_home;
        std.mem.writeInt(u16, broken[0..2], len, .native);
        try expectMac(&.{}, &broken);
    }
}

test "a router counts only on the interface its address is reached through" {
    const Lookup = struct {
        /// 192.168.1.0/24 is on interface 2, though interface 3 is on a
        /// network with the same addresses. Nothing else is known.
        fn interfaceTo(ip: [4]u8) ?u32 {
            return if (ip[0] == 192) 2 else null;
        }
    };
    var buf: [default_route.max_routers][4]u8 = undefined;
    const found = default_route.reached(&.{
        .{ .router = .{ 192, 168, 1, 1 }, .interface = 2 },
        // The other network's router: here, that is another device.
        .{ .router = .{ 192, 168, 1, 77 }, .interface = 3 },
        .{ .router = .{ 10, 8, 0, 1 }, .interface = 9 },
    }, Lookup.interfaceTo, &buf);
    try std.testing.expectEqualSlices([4]u8, &.{.{ 192, 168, 1, 1 }}, found);
}

test "only the best default routes of an interface count" {
    const Lookup = struct {
        fn interfaceTo(ip: [4]u8) ?u32 {
            return ip[0];
        }
    };
    var buf: [default_route.max_routers][4]u8 = undefined;
    const found = default_route.reached(&.{
        // Left over from an old setup; the address may be a printer's.
        .{ .router = .{ 10, 0, 0, 77 }, .interface = 10, .metric = 256 },
        .{ .router = .{ 10, 0, 0, 1 }, .interface = 10, .metric = 25 },
        // Equally good: both are in use.
        .{ .router = .{ 10, 0, 0, 2 }, .interface = 10, .metric = 25 },
        // A VPN's lower metric says nothing about another interface.
        .{ .router = .{ 11, 0, 0, 1 }, .interface = 11, .metric = 1 },
    }, Lookup.interfaceTo, &buf);
    try std.testing.expectEqualSlices([4]u8, &.{ .{ 10, 0, 0, 1 }, .{ 10, 0, 0, 2 }, .{ 11, 0, 0, 1 } }, found);
}

test "interfaceTo names the interface of this machine's own address" {
    // Loopback is one interface on every system.
    const loopback = bindings.interfaceTo(.{ 127, 0, 0, 1 }) orelse return error.NoInterface;
    try std.testing.expect(loopback != 0);
    try std.testing.expectEqual(loopback, bindings.interfaceTo(.{ 127, 0, 0, 1 }));
}

test "routers reads this machine's table, or finds nothing" {
    // What it holds depends on the machine, but it is never an error.
    var buf: [default_route.max_routers][4]u8 = undefined;
    for (default_route.routers(&buf)) |ip| {
        try std.testing.expect(ip[0] != 0 and ip[0] != 127 and ip[0] < 224);
    }
}

test "routers finds the router that route(8) names on macOS" {
    if (builtin.os.tag != .macos) return error.SkipZigTest;
    const allocator = std.testing.allocator;
    const result = try std.process.run(allocator, std.testing.io, .{ .argv = &.{ "/sbin/route", "-n", "get", "default" } });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    const label = "gateway: ";
    const start = std.mem.find(u8, result.stdout, label) orelse return error.SkipZigTest;
    const line = std.mem.sliceTo(result.stdout[start + label.len ..], '\n');
    // A VPN's default route has an interface here, not an address.
    const expected = core.utils.ipStringToBytes(line) catch return error.SkipZigTest;

    // macOS may hide the table from this binary, as it does the ARP
    // table. Once there is a route in it, its router must come out.
    const dump = bindings.dumpRoutes() orelse return error.SkipZigTest;
    defer dump.deinit();
    var routes: Routes = .{};
    default_route.parseSysctl(dump.bytes, &routes);
    if (routes.len == 0) return error.SkipZigTest;

    var buf: [default_route.max_routers][4]u8 = undefined;
    for (default_route.routers(&buf)) |ip| {
        if (std.mem.eql(u8, &ip, &expected)) return;
    }
    return error.RouterNotFound;
}

test "a default route names the router among the hosts found, and adds none" {
    var details = [_]HostDetail{
        // A router with a disk for backups looks like a NAS.
        .{ .ip = .{ 192, 168, 1, 1 }, .kind = .nas },
        .{ .ip = .{ 192, 168, 1, 10 }, .kind = .tv },
        .{ .ip = .{ 192, 168, 1, 11 } },
    };
    // The VPN's router was not found by the scan.
    core.scanner.markRouters(&details, &.{ .{ 10, 8, 0, 1 }, .{ 192, 168, 1, 1 } });
    try std.testing.expectEqual(.router, details[0].kind.?);
    try std.testing.expectEqual(.tv, details[1].kind.?);
    try std.testing.expectEqual(null, details[2].kind);

    core.scanner.markRouters(&details, &.{});
    try std.testing.expectEqual(.tv, details[1].kind.?);
}
