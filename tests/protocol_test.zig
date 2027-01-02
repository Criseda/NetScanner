//! Holds everything `--json` prints to the examples in protocol/, which
//! the tests of both apps read (protocol/README.md).

const std = @import("std");
const core = @import("core");
const ports = core.ports;
const Event = core.events.Event;

const allocator = std.testing.allocator;

const discovery = [_]Event{
    .{ .start = .{ .cidr = "192.168.1.0/24", .first = .{ 192, 168, 1, 0 }, .last = .{ 192, 168, 1, 255 } } },
    .{ .progress = .{ .phase = .sweep, .done = 120, .total = 254 } },
    .{ .host = .{ .ip = .{ 192, 168, 1, 1 }, .source = .ssdp } },
    .{ .host = .{ .ip = .{ 192, 168, 1, 10 }, .source = .tcp } },
    .{ .host = .{ .ip = .{ 192, 168, 1, 25 }, .source = .arp } },
    .{ .progress = .{ .phase = .identify, .done = 3, .total = 3 } },
    resolved(.{ .ip = .{ 192, 168, 1, 1 }, .hostname = "gateway", .mac = .{ 0x00, 0x50, 0x56, 0xa1, 0xb2, 0xc3 }, .vendor = "Example Networks", .kind = .router }),
    resolved(.{ .ip = .{ 192, 168, 1, 10 }, .hostname = "nas-storage", .mac = .{ 0x00, 0x11, 0x32, 0x11, 0x22, 0x33 }, .vendor = "Synology Incorporated", .kind = .nas }),
    resolved(.{ .ip = .{ 192, 168, 1, 25 } }),
    .{ .summary = .{ .found = .{ .hosts = 3 }, .elapsed_ms = 1843 } },
};

/// Port 4 has no name in the port table, so its fields are all null. Only
/// port 443 has a web page, and so a `web` field.
fn portScan() [6]Event {
    return .{
        .{ .port = .{ .port = 22, .service = ports.lookup(22) } },
        .{ .progress = .{ .phase = .ports, .done = 512, .total = 1024 } },
        .{ .port = .{ .port = 4, .service = ports.lookup(4) } },
        .{ .port = .{ .port = 443, .service = ports.lookup(443) } },
        .{ .progress = .{ .phase = .ports, .done = 1024, .total = 1024 } },
        .{ .summary = .{ .found = .{ .open_ports = &.{ 4, 22, 443 } }, .elapsed_ms = 512 } },
    };
}

const off_network = [_]Event{
    .{ .off_network = .{ .ip = .{ 10, 20, 30, 40 } } },
    .{ .answered = .{ .ip = .{ 10, 20, 30, 40 } } },
    .{ .progress = .{ .phase = .ports, .done = 1024, .total = 1024 } },
    .{ .summary = .{ .found = .{ .open_ports = &.{} }, .elapsed_ms = 2140 } },
};

const failure = [_]Event{
    .{ .@"error" = .{ .message = "Invalid subnet '192.168.1.0/33' (use CIDR like 192.168.1.0/24)" } },
};

const neighbors_request = [_]Event{.{ .neighbors_request = .{ .id = 1 } }};

/// A `--resolve` scan's event, with every field asked for.
fn resolved(detail: core.events.HostDetail) Event {
    return .{ .host_detail = .{ .detail = detail, .hostname = true, .vendor = true } };
}

fn expectWritten(example: []const u8, written: []const Event) !void {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    for (written) |event| try event.write(&out.writer);
    try std.testing.expectEqualStrings(example, out.written());
}

test "ns writes the shared examples, byte for byte" {
    try expectWritten(@embedFile("protocol_discovery"), &discovery);
    try expectWritten(@embedFile("protocol_ports"), &portScan());
    try expectWritten(@embedFile("protocol_off-network"), &off_network);
    try expectWritten(@embedFile("protocol_error"), &failure);
}

test "ns asks for the neighbor table, and reads the answer, as the example shows" {
    const example = @embedFile("protocol_neighbors");
    const request_end = std.mem.findScalar(u8, example, '\n').? + 1;
    try expectWritten(example[0..request_end], &neighbors_request);

    const answer = std.mem.trimEnd(u8, example[request_end..], "\n");
    const reply = try core.neighbor_table.parseReply(allocator, answer, 1);
    defer allocator.free(reply.table);
    try std.testing.expectEqual(1, reply.table.len);
    try std.testing.expectEqual([4]u8{ 192, 168, 1, 1 }, reply.table[0].ip);
    try std.testing.expectEqual([6]u8{ 0x00, 0x50, 0x56, 0xa1, 0xb2, 0xc3 }, reply.table[0].mac.?);
}

test "every kind of event has an example" {
    var seen: std.EnumSet(std.meta.Tag(Event)) = .empty;
    for (discovery ++ portScan() ++ off_network ++ failure ++ neighbors_request) |event| seen.insert(event);
    try std.testing.expectEqual(0, seen.complement().count());
}

test "a detail event has only the fields that were asked for" {
    const detail: core.events.HostDetail = .{ .ip = .{ 10, 0, 0, 2 }, .hostname = "tv", .kind = .tv };
    try expectWritten("{\"type\":\"host_detail\",\"ip\":\"10.0.0.2\",\"hostname\":\"tv\"}\n", &.{
        .{ .host_detail = .{ .detail = detail, .hostname = true, .vendor = false } },
    });
    try expectWritten("{\"type\":\"host_detail\",\"ip\":\"10.0.0.2\",\"mac\":null,\"vendor\":null}\n", &.{
        .{ .host_detail = .{ .detail = detail, .hostname = false, .vendor = true } },
    });
}

test "text from the network cannot break an event's line" {
    try expectWritten("{\"type\":\"error\",\"message\":\"a\\\"b\\n\"}\n", &.{.{ .@"error" = .{ .message = "a\"b\n" } }});
}
