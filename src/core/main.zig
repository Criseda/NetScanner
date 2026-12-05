const std = @import("std");
const builtin = @import("builtin");
const utils = @import("utils.zig");
const scanner = @import("scanner.zig");
const connects = @import("connects.zig");
const ports = @import("ports.zig");
const progress = @import("progress.zig");
const interrupt = @import("interrupt.zig");
const neighbor_table = @import("neighbor_table.zig");
const live_status = @import("live.zig");
const Live = live_status.Live;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();

    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) {
        try utils.printUsage(io);
        return;
    }

    const command = args[1];
    // Decided up front so even argument errors come out in the format
    // the caller asked for.
    const json = hasFlag(args[2..], "--json");

    if (std.mem.eql(u8, command, "--help") or std.mem.eql(u8, command, "-h")) {
        try utils.printUsage(io);
    } else if (std.mem.eql(u8, command, "--version") or std.mem.eql(u8, command, "-v")) {
        try utils.printVersion(io);
    } else if (std.mem.eql(u8, command, "-p")) {
        try runPortScan(gpa, io, init.environ_map, args, json);
    } else if (std.mem.eql(u8, command, "-s")) {
        try runSubnetScan(gpa, io, init.environ_map, args, json);
    } else {
        try utils.printUsage(io);
        std.process.exit(1);
    }
}

/// Whether to show the status line (live.zig) instead of streaming
/// each result: only for text output with both stdout and stderr on a
/// terminal. Piped or redirected output keeps streaming line by line,
/// so scripts and `> hosts.txt` see exactly what they always did, and
/// so does a terminal that cannot show the line: `TERM=dumb`, which
/// cannot redraw it, or one that reports a size of zero.
fn wantsStatusLine(io: std.Io, env: *const std.process.Environ.Map, json: bool) bool {
    if (json) return false;
    if (live_status.isDumbTerminal(env.get("TERM"))) return false;
    const stdout_tty = std.Io.File.stdout().isTty(io) catch return false;
    const stderr_tty = std.Io.File.stderr().isTty(io) catch return false;
    return stdout_tty and stderr_tty and live_status.canDraw(io);
}

/// Turn on what a scan in a terminal gets (see wantsStatusLine): the
/// status line, drawn by `live`, and graceful Ctrl+C. True when it is
/// on; the scan then takes `live.display()` and stops streaming.
fn setUpInteractive(io: std.Io, env: *const std.process.Environ.Map, json: bool, live: *Live) bool {
    if (!wantsStatusLine(io, env, json)) return false;
    interrupt.install();
    live.glyphs = live_status.glyphs(io, env);
    return true;
}

/// "Scanning <target>" for the status line, in caller storage that
/// outlives the scan. Falls back to a bare verb if the target is long.
fn scanLabel(buf: []u8, target: []const u8) []const u8 {
    return std.mem.print(buf, "Scanning {s}", .{target}) catch "Scanning";
}

fn hasFlag(args: []const [:0]const u8, flag: []const u8) bool {
    for (args) |arg| {
        if (std.mem.eql(u8, arg, flag)) return true;
    }
    return false;
}

/// Report a usage or input error and exit with status 1, so callers can
/// tell failure from "scanned, found nothing" without parsing text.
/// Text mode keeps the familiar `NetScanner: ...` line on stderr; JSON
/// mode emits `{"type":"error","message":...}` on stdout, where the
/// caller is already reading events.
fn fail(io: std.Io, json: bool, comptime fmt: []const u8, args: anytype) noreturn {
    var msg_buf: [256]u8 = undefined;
    const msg = std.mem.print(&msg_buf, fmt, args) catch fmt;
    if (json) {
        var esc_buf: [512]u8 = undefined;
        var stdout_mutex: std.Io.Mutex = .init;
        utils.printStdout(io, &stdout_mutex, "{{\"type\":\"error\",\"message\":\"{s}\"}}\n", .{utils.jsonEscape(&esc_buf, msg)});
    } else {
        std.debug.print("NetScanner: {s}\n", .{msg});
    }
    std.process.exit(1);
}

/// `ns -p <ip> <port-range> [--timeout <ms>] [--json]`: scan one host
/// for open ports. Without --timeout, each probe waits as long as the
/// host's answers so far suggest (100-500ms); --timeout fixes the wait
/// instead, for networks slower than that or to pin it exactly.
fn runPortScan(allocator: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, args: []const [:0]const u8, json: bool) !void {
    if (args.len < 4) {
        if (json) fail(io, json, "Usage: ns -p <ip> <port-range>", .{});
        try utils.printUsage(io);
        std.process.exit(1);
    }

    const ip_bytes = utils.ipStringToBytes(args[2]) catch fail(io, json, "Invalid IP address", .{});

    const port_array = utils.splitStringToIntArray(allocator, args[3], '-') catch
        fail(io, json, "Invalid port range", .{});
    defer allocator.free(port_array);
    if (port_array.len != 2) fail(io, json, "Please provide two ports", .{});

    // Accept the range in either order. scanPorts itself rejects
    // reversed ranges (error.InvalidPortRange); the CLI normalizes
    // first so users never have to care which side is larger.
    if (port_array[0] > port_array[1]) {
        const temp = port_array[0];
        port_array[0] = port_array[1];
        port_array[1] = temp;
    }

    // Options after the range: `--timeout <ms>` and `--json`.
    var timeout_ms: ?u16 = null;
    var arg_i: usize = 4;
    while (arg_i < args.len) : (arg_i += 1) {
        if (std.mem.eql(u8, args[arg_i], "--json")) continue;
        if (!std.mem.eql(u8, args[arg_i], "--timeout")) fail(io, json, "Unknown option", .{});
        arg_i += 1;
        if (arg_i >= args.len) fail(io, json, "--timeout needs a value in milliseconds (1-60000)", .{});
        const parsed = std.fmt.parseInt(u16, args[arg_i], 10) catch fail(io, json, "Invalid timeout", .{});
        if (parsed == 0 or parsed > 60000) fail(io, json, "Timeout must be 1-60000 ms", .{});
        timeout_ms = parsed;
    }

    const ip_address = [4]u8{ ip_bytes[0], ip_bytes[1], ip_bytes[2], ip_bytes[3] };

    // The tracker and the line drawing it outlive the scan; the scan
    // starts and ends the line itself.
    var tracker: progress.Tracker = .{};
    var label_buf: [64]u8 = undefined;
    var live: Live = .init(io, &tracker, scanLabel(&label_buf, args[2]), .{ .one = "open port", .many = "open ports" });
    const interactive = setUpInteractive(io, env, json, &live);

    const started = std.Io.Clock.now(.awake, io);
    var open_ports = scanner.scanPorts(
        allocator,
        io,
        ip_address,
        port_array[0],
        port_array[1],
        .{
            .timeout_ms = timeout_ms,
            .run = .{
                .json = json,
                .stream_results = !interactive,
                .tracker = &tracker,
                .display = if (interactive) live.display() else null,
                .cancel = interrupt.flag(),
            },
        },
    ) catch |err| switch (err) {
        // Better no answer than a wrong one: the ports it never got to
        // would have looked closed.
        error.OutOfSockets => fail(io, json, "Out of sockets: the system would not open one for {d}s, so the scan stopped (try again in a moment)", .{connects.STALL_LIMIT_NS / std.time.ns_per_s}),
        else => return err,
    };
    defer open_ports.deinit(allocator);
    const elapsed_ns = started.durationTo(std.Io.Clock.now(.awake, io)).nanoseconds;

    var stdout_mutex: std.Io.Mutex = .init;
    if (json) {
        const elapsed_ms: i64 = @intCast(@divTrunc(elapsed_ns, std.time.ns_per_ms));
        utils.printStdout(io, &stdout_mutex, "{{\"type\":\"summary\",\"open_ports\":[", .{});
        for (open_ports.items, 0..) |port, i| {
            if (i > 0) utils.printStdout(io, &stdout_mutex, ",", .{});
            utils.printStdout(io, &stdout_mutex, "{d}", .{port});
        }
        utils.printStdout(io, &stdout_mutex, "],\"elapsed_ms\":{d}}}\n", .{elapsed_ms});
    } else if (open_ports.items.len == 0) {
        // Same closing line as the table's and the subnet scans': the
        // time, and whether the scan was stopped early.
        const seconds = @as(f64, @floatFromInt(elapsed_ns)) / std.time.ns_per_s;
        utils.printStdout(io, &stdout_mutex, "No open ports found ({d:.1}s{s})\n", .{ seconds, scanner.interruptedNote(interrupt.requested()) });
    } else {
        printPortTable(io, &stdout_mutex, open_ports.items, elapsed_ns);
    }
    if (interrupt.requested()) interrupt.exitInterrupted();
}

/// The closing recap of a text port scan: one row per open port with its
/// display name, the IANA assignment (`-` when the name comes only from
/// common use) and a description, then a count and the elapsed time.
/// Takes the lock once so the table cannot interleave with anything.
fn printPortTable(io: std.Io, stdout_mutex: *std.Io.Mutex, open_ports: []const u16, elapsed_ns: i96) void {
    const seconds = @as(f64, @floatFromInt(elapsed_ns)) / std.time.ns_per_s;
    const noun: []const u8 = if (open_ports.len == 1) "open port" else "open ports";

    stdout_mutex.lockUncancelable(io);
    defer stdout_mutex.unlock(io);
    var buf: [1024]u8 = undefined;
    var writer = utils.stdoutWriter(io, &buf);
    const out = &writer.interface;

    // Labels are at most 20 characters and IANA names 15
    // (scripts/generate_ports.py), so these widths keep columns aligned.
    const row = "{s: <7}{s: <22}{s: <17}{s}\n";
    out.print(row, .{ "PORT", "SERVICE", "IANA", "DESCRIPTION" }) catch return;
    for (open_ports) |port| {
        var port_buf: [5]u8 = undefined;
        const port_str = std.mem.print(&port_buf, "{d}", .{port}) catch unreachable;
        const service = ports.lookup(port);
        out.print(row, .{
            port_str,
            if (service) |s| s.name else "-",
            if (service) |s| s.iana orelse "-" else "-",
            if (service) |s| s.description orelse "-" else "-",
        }) catch return;
        out.flush() catch return;
    }
    out.print("{d} {s} ({d:.1}s{s})\n", .{ open_ports.len, noun, seconds, scanner.interruptedNote(interrupt.requested()) }) catch {};
    out.flush() catch {};
}

/// `ns -s <subnet> [options]`: find live hosts. Fast TCP + ARP discovery
/// by default, one-ping-per-host with --ping. Optional --resolve,
/// --hostname, --vendor, --oui-file, --json and --neighbor-table.
fn runSubnetScan(allocator: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, args: []const [:0]const u8, json: bool) !void {
    if (args.len < 3) {
        if (json) fail(io, json, "Usage: ns -s <subnet>", .{});
        try utils.printUsage(io);
        std.process.exit(1);
    }
    const cidr = args[2];
    var scan_options: scanner.NetworkScanOptions = .{ .run = .{ .json = json } };
    var neighbor_parent: neighbor_table.Parent = .{};
    defer neighbor_parent.deinit(allocator);

    var i: usize = 3;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--ping")) {
            scan_options.ping = true;
        } else if (std.mem.eql(u8, arg, "--json")) {
            // Already read by main.
        } else if (std.mem.eql(u8, arg, "--resolve")) {
            scan_options.resolve_hostname = true;
            scan_options.resolve_vendor = true;
        } else if (std.mem.eql(u8, arg, "--hostname")) {
            scan_options.resolve_hostname = true;
        } else if (std.mem.eql(u8, arg, "--vendor")) {
            scan_options.resolve_vendor = true;
        } else if (std.mem.eql(u8, arg, "--oui-file")) {
            i += 1;
            if (i >= args.len) fail(io, json, "--oui-file requires a file path", .{});
            scan_options.oui_file = args[i];
            scan_options.resolve_vendor = true;
        } else if (std.mem.startsWith(u8, arg, "--neighbor-table=")) {
            // For apps that run `ns` and can read the table when `ns`
            // cannot (macOS; see neighbor_table.zig). "kernel" is the
            // default, accepted so callers can always pass the flag.
            const source = arg["--neighbor-table=".len..];
            if (std.mem.eql(u8, source, "parent")) {
                if (!json) fail(io, json, "--neighbor-table=parent needs --json", .{});
                if (builtin.os.tag == .windows) fail(io, json, "--neighbor-table=parent is not supported on Windows", .{});
                scan_options.neighbor_parent = &neighbor_parent;
            } else if (std.mem.eql(u8, source, "kernel")) {
                scan_options.neighbor_parent = null;
            } else {
                fail(io, json, "--neighbor-table must be 'kernel' or 'parent'", .{});
            }
        } else {
            if (!json) try utils.printUsage(io);
            fail(io, json, "Unknown option '{s}'", .{arg});
        }
    }

    // The tracker and the line drawing it outlive the scan; the scan
    // starts the line after its header and ends it before the results.
    var tracker: progress.Tracker = .{};
    var label_buf: [64]u8 = undefined;
    var live: Live = .init(io, &tracker, scanLabel(&label_buf, cidr), .{ .one = "host found", .many = "hosts found" });
    const interactive = setUpInteractive(io, env, json, &live);
    scan_options.run.stream_results = !interactive;
    scan_options.run.tracker = &tracker;
    scan_options.run.display = if (interactive) live.display() else null;
    scan_options.run.cancel = interrupt.flag();

    // A bad subnet used to escape as a raw Zig error trace; report it
    // like every other input error instead.
    scanner.scanNetwork(allocator, io, cidr, scan_options) catch |err| switch (err) {
        error.InvalidCidr, error.InvalidIpAddress, error.InvalidPrefixLength, error.InvalidCharacter, error.Overflow => fail(io, json, "Invalid subnet '{s}' (use CIDR like 192.168.1.0/24)", .{cidr}),
        error.PingUnavailable => fail(io, json, "--ping: the system would not open an ICMP socket (out of handles?), so nothing was pinged", .{}),
        else => return err,
    };
    if (interrupt.requested()) interrupt.exitInterrupted();
}
