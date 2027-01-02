const std = @import("std");
const builtin = @import("builtin");
const core = @import("core");
const bindings = @import("bindings");
const reach = core.reach;

test "only addresses that many networks use are private" {
    const private = [_][4]u8{ .{ 10, 0, 0, 1 }, .{ 172, 16, 0, 1 }, .{ 172, 31, 255, 254 }, .{ 192, 168, 1, 1 }, .{ 169, 254, 3, 4 } };
    for (private) |ip| try std.testing.expect(reach.isPrivate(ip));
    const others = [_][4]u8{ .{ 127, 0, 0, 1 }, .{ 8, 8, 8, 8 }, .{ 172, 15, 0, 1 }, .{ 172, 32, 0, 1 }, .{ 192, 167, 1, 1 }, .{ 169, 253, 0, 1 }, .{ 100, 64, 0, 1 } };
    for (others) |ip| try std.testing.expect(!reach.isPrivate(ip));
}

test "this computer's own networks have a route of their own" {
    try std.testing.expectEqual(false, bindings.takesDefaultRoute(.{ 127, 0, 0, 1 }) orelse return error.SkipZigTest);
    // Any address of this computer on a private network, and the one next to it.
    const ranges = [_][2][4]u8{
        .{ .{ 10, 0, 0, 0 }, .{ 10, 255, 255, 255 } },
        .{ .{ 172, 16, 0, 0 }, .{ 172, 31, 255, 255 } },
        .{ .{ 192, 168, 0, 0 }, .{ 192, 168, 255, 255 } },
    };
    for (ranges) |range| {
        const own = bindings.MulticastSocket.localAddress(range[0], range[1]) orelse continue;
        try std.testing.expect(!reach.isOffNetwork(own));
        try std.testing.expect(!reach.isOffNetwork(.{ own[0], own[1], own[2], own[3] ^ 1 }));
    }
}

test "an address of no network takes the default route, also once it was used" {
    // TEST-NET-3 (RFC 5737): nobody's, so only a default route leads to it.
    const nowhere = [4]u8{ 203, 0, 113, 1 };
    const before = bindings.takesDefaultRoute(nowhere) orelse return error.SkipZigTest;
    try std.testing.expect(before);
    if (builtin.single_threaded) return error.SkipZigTest;
    var open = try core.scanner.scanPorts(std.testing.allocator, std.testing.io, nowhere, 9, 9, .{
        .timeout_ms = 20,
        .run = .{ .stream_results = false },
    });
    open.deinit(std.testing.allocator);
    // macOS keeps a route for each address in use. Not known is fine, and
    // "a route of its own" is not.
    try std.testing.expect(bindings.takesDefaultRoute(nowhere) orelse true);
}

test "a public address is never off the network" {
    try std.testing.expect(!reach.isOffNetwork(.{ 127, 0, 0, 1 }));
    try std.testing.expect(!reach.isOffNetwork(.{ 203, 0, 113, 1 }));
}
