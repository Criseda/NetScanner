const std = @import("std");
const scanner = @import("core").scanner;

/// The example the apps' tests read (protocol/README.md).
const example = @embedFile("protocol_discovery");

test "host_detail events are written as the shared example shows" {
    const details = [_]scanner.HostDetail{
        .{ .ip = .{ 192, 168, 1, 1 }, .hostname = "gateway", .mac = .{ 0x00, 0x50, 0x56, 0xa1, 0xb2, 0xc3 }, .vendor = "Example Networks", .kind = .router },
        .{ .ip = .{ 192, 168, 1, 10 }, .hostname = "nas-storage", .mac = .{ 0x00, 0x11, 0x32, 0x11, 0x22, 0x33 }, .vendor = "Synology Incorporated", .kind = .nas },
        .{ .ip = .{ 192, 168, 1, 25 } },
    };
    var buf: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buf);
    for (details) |detail| try scanner.printJsonDetail(&out, detail, .{ .resolve_hostname = true, .resolve_vendor = true });

    var expected: [1024]u8 = undefined;
    var want: std.Io.Writer = .fixed(&expected);
    var lines = std.mem.splitScalar(u8, example, '\n');
    while (lines.next()) |line| {
        if (std.mem.find(u8, line, "\"host_detail\"") != null) try want.print("{s}\n", .{line});
    }
    try std.testing.expectEqualStrings(want.buffered(), out.buffered());
}

test "kind comes only with both the name and the manufacturer" {
    var buf: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buf);
    try scanner.printJsonDetail(&out, .{ .ip = .{ 10, 0, 0, 2 }, .hostname = "tv", .kind = .tv }, .{ .resolve_hostname = true });
    try std.testing.expectEqualStrings("{\"type\":\"host_detail\",\"ip\":\"10.0.0.2\",\"hostname\":\"tv\"}\n", out.buffered());
}
