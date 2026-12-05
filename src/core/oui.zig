//! Embedded OUI manufacturer database for NetScanner.
//! Embeds the complete Wireshark / IEEE OUI database (~40,000 entries)
//! pre-packed as a compact, memory-mapped binary lookup table in .rodata.

const std = @import("std");
const packed_db = @import("packed_db.zig");

pub const OuiEntry = struct {
    prefix: [3]u8,
    vendor: []const u8,
};

/// One record of oui.bin (header layout: see packed_db.zig): the
/// 3-byte prefix, the name's length, and the name's offset into the
/// string pool as a little-endian u32 (`<3sBI` in
/// scripts/generate_oui.py). Records are read byte by byte, since they
/// need not be aligned.
const RECORD_SIZE = 8;

/// Pre-packed binary database embedded directly into .rodata.
const db = packed_db.open(@embedFile("data/oui.bin"), "NSOU", 1, RECORD_SIZE);

pub const EMBEDDED_COUNT: usize = db.entry_count;

/// Search the embedded ~40,000 OUI database using binary search.
/// Lookup is sub-microsecond (< 20ns) with zero memory allocations.
pub fn lookupEmbeddedVendor(mac: [6]u8) ?[]const u8 {
    const target = [3]u8{ mac[0], mac[1], mac[2] };
    var low: usize = 0;
    var high: usize = db.entry_count;

    while (low < high) {
        const mid = low + (high - low) / 2;
        const entry = db.record(mid);

        const cmp = std.mem.order(u8, &target, entry[0..3]);
        switch (cmp) {
            .lt => high = mid,
            .gt => low = mid + 1,
            .eq => {
                const name_len = entry[3];
                const name_offset = std.mem.readInt(u32, entry[4..8], .little);
                if (name_offset + name_len > db.strings.len) return null;
                return db.strings[name_offset .. name_offset + name_len];
            },
        }
    }
    return null;
}

/// Parse a single line from a Wireshark `manuf` or IEEE OUI database file.
/// Supports comments (`#`), varying whitespace, and `:` or `-` hex octet delimiters.
/// Returns null for comments, blank lines, or malformed entries.
pub fn parseManufLine(raw_line: []const u8) ?OuiEntry {
    const line = std.mem.trim(u8, raw_line, " \t\r");
    if (line.len == 0 or line[0] == '#') return null;

    var tokens = std.mem.tokenizeAny(u8, line, " \t");
    const mac_str = tokens.next() orelse return null;
    const short_name = tokens.next() orelse return null;
    const rest = tokens.rest();
    const vendor_name = if (rest.len > 0) std.mem.trim(u8, rest, " \t") else short_name;

    var hex_iter = std.mem.tokenizeAny(u8, mac_str, ":-");
    const h0 = hex_iter.next() orelse return null;
    const h1 = hex_iter.next() orelse return null;
    const h2 = hex_iter.next() orelse return null;
    if (h0.len == 0 or h0.len > 2 or h1.len == 0 or h1.len > 2 or h2.len == 0 or h2.len > 2) return null;

    const b0 = std.fmt.parseInt(u8, h0, 16) catch return null;
    const b1 = std.fmt.parseInt(u8, h1, 16) catch return null;
    const b2 = std.fmt.parseInt(u8, h2, 16) catch return null;

    return OuiEntry{
        .prefix = .{ b0, b1, b2 },
        .vendor = vendor_name,
    };
}

fn ouiEntryLessThan(_: void, a: OuiEntry, b: OuiEntry) bool {
    return std.mem.order(u8, &a.prefix, &b.prefix) == .lt;
}

fn comparePrefix(key: [3]u8, mid: OuiEntry) std.math.Order {
    return std.mem.order(u8, &key, &mid.prefix);
}

pub const OuiDatabase = struct {
    allocator: std.mem.Allocator,
    custom_entries: ?std.ArrayList(OuiEntry) = null,

    pub fn init(allocator: std.mem.Allocator) OuiDatabase {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *OuiDatabase) void {
        if (self.custom_entries) |*entries| {
            for (entries.items) |e| {
                self.allocator.free(e.vendor);
            }
            entries.deinit(self.allocator);
            self.custom_entries = null;
        }
    }

    /// Load an external Wireshark `manuf` or standard IEEE OUI text file.
    /// Replaces any previously loaded custom entries and sorts entries for binary search.
    /// A file of 64 MiB or more is refused (error.StreamTooLong), so a
    /// wrong path (a disk image, say) cannot fill memory.
    pub fn loadFile(self: *OuiDatabase, io: std.Io, path: []const u8) !void {
        // Free any previously allocated custom entries before loading a new file.
        self.deinit();

        const content = try std.Io.Dir.cwd().readFileAlloc(io, path, self.allocator, .limited(64 * 1024 * 1024));
        defer self.allocator.free(content);

        var list: std.ArrayList(OuiEntry) = .empty;
        errdefer {
            for (list.items) |e| self.allocator.free(e.vendor);
            list.deinit(self.allocator);
        }

        var lines = std.mem.splitScalar(u8, content, '\n');
        while (lines.next()) |raw_line| {
            const entry = parseManufLine(raw_line) orelse continue;
            const duped_vendor = try self.allocator.dupe(u8, entry.vendor);
            try list.append(self.allocator, .{
                .prefix = entry.prefix,
                .vendor = duped_vendor,
            });
        }

        std.mem.sort(OuiEntry, list.items, {}, ouiEntryLessThan);

        self.custom_entries = list;
    }

    /// Look up the hardware vendor for a given MAC address.
    /// Checks the custom database if one was loaded; falls back to the embedded
    /// ~40,000-entry database if not found or if no custom database was provided.
    pub fn lookup(self: OuiDatabase, mac: [6]u8) ?[]const u8 {
        if (self.custom_entries) |entries| {
            const target = [3]u8{ mac[0], mac[1], mac[2] };
            const idx = std.sort.binarySearch(OuiEntry, entries.items, target, comparePrefix) orelse return lookupEmbeddedVendor(mac);
            return entries.items[idx].vendor;
        }
        return lookupEmbeddedVendor(mac);
    }
};
