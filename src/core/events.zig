//! The `--json` protocol: every event `ns` can print, one JSON object
//! per line (docs/README.md, "Machine-readable output").
//!
//! They are all written here, so that tests/protocol_test.zig can hold
//! each one to the examples in protocol/, which the tests of both apps
//! read. A field renamed here, or an event without an example, fails
//! those tests instead of breaking an app.

const std = @import("std");
const utils = @import("utils.zig");
const kind = @import("kind.zig");
const ports = @import("ports.zig");
const progress = @import("progress.zig");

/// How a host was found (`host.source`).
pub const HostSource = enum { tcp, arp, ping, mdns, ssdp };

/// What a scan worked out about one host, once discovery is done.
pub const HostDetail = struct {
    ip: [4]u8,
    hostname: ?[]const u8 = null,
    mac: ?[6]u8 = null,
    vendor: ?[]const u8 = null,
    kind: ?kind.Kind = null,
};

/// One event. The names of the fields are its `type`s.
pub const Event = union(enum) {
    /// A subnet scan begins; `first`..`last` is its whole range.
    start: struct { cidr: []const u8, first: [4]u8, last: [4]u8 },
    host: struct { ip: [4]u8, source: HostSource },
    /// Only the fields that were asked for appear, and an unresolved one
    /// is null. `kind` draws on both the name and the manufacturer, so
    /// it comes with `--resolve`, which asks for both.
    host_detail: struct { detail: HostDetail, hostname: bool, vendor: bool },
    /// Always carries all four service fields (null when unknown), so
    /// consumers need no presence checks. `web` is there only for a port
    /// known to serve a web page.
    port: struct { port: u16, service: ?ports.Service },
    /// The host of a port scan has answered nothing so far, and is not on
    /// a network of this computer (see reach.zig). At most once in a scan,
    /// which goes on.
    off_network: struct { ip: [4]u8 },
    /// Takes an `off_network` back: the host has answered after all. An
    /// answer is an open port, or a refusal, which no other event tells of.
    answered: struct { ip: [4]u8 },
    progress: struct { phase: progress.Phase, done: usize, total: usize },
    /// The last event of a scan.
    summary: struct { found: Found, elapsed_ms: i64 },
    /// An input error; `ns` exits with status 1 right after.
    @"error": struct { message: []const u8 },
    /// Asks the parent for the ARP table (see neighbor_table.zig).
    neighbors_request: struct { id: u32 },

    pub const Found = union(enum) { hosts: usize, open_ports: []const u16 };

    /// Write the event as one line.
    pub fn write(event: Event, out: *std.Io.Writer) std.Io.Writer.Error!void {
        // A hostname has at most 255 bytes and a manufacturer's name is
        // shorter; what does not fit is cut (see utils.jsonEscape).
        var buf: [770]u8 = undefined;
        var ip_buf: [15]u8 = undefined;
        try out.print("{{\"type\":\"{s}\"", .{@tagName(event)});
        switch (event) {
            .start => |e| {
                try out.print(",\"mode\":\"subnet\",\"cidr\":{s}", .{utils.jsonStringOrNull(&buf, e.cidr)});
                try out.print(",\"first\":\"{s}\"", .{utils.formatIp(&ip_buf, e.first)});
                try out.print(",\"last\":\"{s}\"", .{utils.formatIp(&ip_buf, e.last)});
            },
            .host => |e| try out.print(",\"ip\":\"{s}\",\"source\":\"{s}\"", .{
                utils.formatIp(&ip_buf, e.ip), @tagName(e.source),
            }),
            .host_detail => |e| {
                const d = e.detail;
                try out.print(",\"ip\":\"{s}\"", .{utils.formatIp(&ip_buf, d.ip)});
                if (e.hostname) try out.print(",\"hostname\":{s}", .{utils.jsonStringOrNull(&buf, d.hostname)});
                if (e.vendor) {
                    var mac_buf: [17]u8 = undefined;
                    const mac = if (d.mac) |m| utils.formatMac(&mac_buf, m) else null;
                    try out.print(",\"mac\":{s}", .{utils.jsonStringOrNull(&buf, mac)});
                    try out.print(",\"vendor\":{s}", .{utils.jsonStringOrNull(&buf, d.vendor)});
                }
                if (e.hostname and e.vendor) {
                    try out.print(",\"kind\":{s}", .{utils.jsonStringOrNull(&buf, if (d.kind) |k| @tagName(k) else null)});
                }
            },
            .port => |e| {
                try out.print(",\"port\":{d}", .{e.port});
                try out.print(",\"service\":{s}", .{utils.jsonStringOrNull(&buf, if (e.service) |s| s.name else null)});
                try out.print(",\"iana\":{s}", .{utils.jsonStringOrNull(&buf, if (e.service) |s| s.iana else null)});
                try out.print(",\"description\":{s}", .{utils.jsonStringOrNull(&buf, if (e.service) |s| s.description else null)});
                try out.print(",\"category\":{s}", .{utils.jsonStringOrNull(&buf, if (e.service) |s| s.category else null)});
                if (e.service) |s| if (s.web) |web| try out.print(",\"web\":\"{s}\"", .{@tagName(web)});
            },
            inline .off_network, .answered => |e| try out.print(",\"ip\":\"{s}\"", .{utils.formatIp(&ip_buf, e.ip)}),
            .progress => |e| try out.print(",\"phase\":\"{s}\",\"done\":{d},\"total\":{d}", .{
                @tagName(e.phase), e.done, e.total,
            }),
            .summary => |e| {
                switch (e.found) {
                    .hosts => |count| try out.print(",\"hosts\":{d}", .{count}),
                    .open_ports => |open| {
                        try out.writeAll(",\"open_ports\":[");
                        for (open, 0..) |port, i| {
                            if (i > 0) try out.writeAll(",");
                            try out.print("{d}", .{port});
                        }
                        try out.writeAll("]");
                    },
                }
                try out.print(",\"elapsed_ms\":{d}", .{e.elapsed_ms});
            },
            .@"error" => |e| try out.print(",\"message\":{s}", .{utils.jsonStringOrNull(&buf, e.message)}),
            .neighbors_request => |e| try out.print(",\"id\":{d}", .{e.id}),
        }
        try out.writeAll("}\n");
    }

    /// Print the event to stdout, whole: `mutex` keeps other threads'
    /// lines out of it.
    pub fn print(event: Event, io: std.Io, mutex: *std.Io.Mutex) void {
        mutex.lockUncancelable(io);
        defer mutex.unlock(io);
        event.printLocked(io);
    }

    /// The same, for a caller that already holds the lock.
    pub fn printLocked(event: Event, io: std.Io) void {
        var buf: [1024]u8 = undefined;
        var writer = utils.stdoutWriter(io, &buf);
        event.write(&writer.interface) catch {};
        writer.interface.flush() catch {};
    }
};
