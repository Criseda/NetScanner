//! The packets of multicast discovery: what `ns -s` sends to the mDNS
//! and SSDP groups, and how it reads what comes back. Many LAN devices
//! (phones, printers, TVs, speakers) drop unsolicited TCP and ICMP yet
//! answer service discovery, so one query to each group finds them
//! while the TCP sweep runs. The sockets live in src/c/multicast.c and
//! the listener in scanner.zig; nothing here touches the network, so
//! tests can exercise all of it.

const std = @import("std");

pub const MDNS_GROUP = [4]u8{ 224, 0, 0, 251 };
pub const MDNS_PORT: u16 = 5353;
pub const SSDP_GROUP = [4]u8{ 239, 255, 255, 250 };
pub const SSDP_PORT: u16 = 1900;

/// mDNS service enumeration (RFC 6763 section 9): "which service types
/// are on this link?" Every responder that offers any service answers.
/// Sent from an ephemeral port, it is a "legacy unicast" query (RFC
/// 6762 section 6.7), so the answers come straight back to that port.
pub const services_query = dnsQuery(0x4E53, &.{ "_services", "_dns-sd", "_udp", "local" }, DNS_TYPE_PTR);

/// Who casts, and who takes AirPlay? The answers carry the device's
/// model, which the list of service types does not (see kind.zig).
pub const model_queries = [_]ModelQuery{
    .{ .service = "_googlecast._tcp.local", .packet = dnsQuery(0x4E55, &.{ "_googlecast", "_tcp", "local" }, DNS_TYPE_PTR) },
    .{ .service = "_airplay._tcp.local", .packet = dnsQuery(0x4E56, &.{ "_airplay", "_tcp", "local" }, DNS_TYPE_PTR) },
};
const ModelQuery = struct { service: []const u8, packet: []const u8 };

/// SSDP search for everything (UPnP Device Architecture 1.1, 1.3.2).
/// MX 1 lets devices spread their answers over at most a second, which
/// a /24 sweep covers.
pub const ssdp_search =
    "M-SEARCH * HTTP/1.1\r\n" ++
    "HOST: 239.255.255.250:1900\r\n" ++
    "MAN: \"ssdp:discover\"\r\n" ++
    "MX: 1\r\n" ++
    "ST: ssdp:all\r\n" ++
    "\r\n";

const DNS_TYPE_A: u16 = 1;
const DNS_TYPE_PTR: u16 = 12;
const DNS_TYPE_TXT: u16 = 16;
const DNS_TYPE_SRV: u16 = 33;
const DNS_CLASS_IN: u16 = 1;
const DNS_HEADER_LEN = 12;

/// A one-question DNS query for `labels`, built at compile time.
fn dnsQuery(comptime id: u16, comptime labels: []const []const u8, comptime qtype: u16) []const u8 {
    comptime {
        var packet: []const u8 = &.{
            id >> 8, id & 0xFF, // ID
            0, 0, // flags: standard query
            0, 1, // QDCOUNT
            0, 0, 0, 0, 0, 0, // ANCOUNT, NSCOUNT, ARCOUNT
        };
        for (labels) |label| packet = packet ++ [_]u8{label.len} ++ label;
        packet = packet ++ [_]u8{ 0, qtype >> 8, qtype & 0xFF, DNS_CLASS_IN >> 8, DNS_CLASS_IN & 0xFF };
        const final = packet[0..packet.len].*;
        return &final;
    }
}

/// The unicast mDNS name query for `ip` ("d.c.b.a.in-addr.arpa PTR"),
/// as resolver.resolveHostName sends it, built in `buf`. Sent to a
/// responder the moment it shows up, so its name is already known when
/// `--hostname` asks for it.
pub fn reverseQuery(buf: *[64]u8, ip: [4]u8) []const u8 {
    const header = [_]u8{ 0x4E, 0x54, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 };
    @memcpy(buf[0..header.len], &header);
    var len: usize = header.len;
    var i: usize = 4;
    while (i > 0) {
        i -= 1;
        const digits = std.fmt.bufPrint(buf[len + 1 ..], "{d}", .{ip[i]}) catch unreachable;
        buf[len] = @intCast(digits.len);
        len += 1 + digits.len;
    }
    const tail = [_]u8{ 7, 'i', 'n', '-', 'a', 'd', 'd', 'r', 4, 'a', 'r', 'p', 'a', 0, 0, DNS_TYPE_PTR, 0, DNS_CLASS_IN };
    @memcpy(buf[len..][0..tail.len], &tail);
    return buf[0 .. len + tail.len];
}

/// Which protocol a datagram that reached the discovery socket speaks.
pub const Kind = enum { mdns, ssdp };

/// What a reply is, or null for anything that is neither an SSDP search
/// response nor a DNS response (only replies count as proof of life,
/// never a stray query).
pub fn classify(data: []const u8) ?Kind {
    const ssdp_ok = "HTTP/1.1 200";
    if (data.len >= ssdp_ok.len and std.ascii.eqlIgnoreCase(data[0..ssdp_ok.len], ssdp_ok)) return .ssdp;
    // QR set (a response) and opcode 0 (a standard query's answer).
    if (data.len >= DNS_HEADER_LEN and data[2] & 0xF8 == 0x80) return .mdns;
    return null;
}

/// The name an mDNS reply from `from` gives that host, decoded into
/// `out` (e.g. "printer.local"): the answer to a reverse query for it
/// ("d.c.b.a.in-addr.arpa PTR name") if there is one, otherwise the
/// owner of an address record pointing at it ("name A from"). Null when
/// the reply names nobody at that address, or is malformed. The address
/// itself written as a name ("192-168-1-10.local") is no name either.
pub fn hostName(packet: []const u8, from: [4]u8, out: *[256]u8) ?[]const u8 {
    var reverse_buf: [32]u8 = undefined;
    const reverse = std.fmt.bufPrint(&reverse_buf, "{d}.{d}.{d}.{d}.in-addr.arpa", .{ from[3], from[2], from[1], from[0] }) catch unreachable;

    var records = Records.init(packet) catch return null;
    var owner_buf: [256]u8 = undefined;
    var by_address: ?[]const u8 = null;
    while (records.next() catch return null) |record| {
        if (record.rtype == DNS_TYPE_PTR) {
            const owner = decodeName(packet, record.owner, &owner_buf) orelse continue;
            if (!std.ascii.eqlIgnoreCase(owner, reverse)) continue;
            const name = decodeName(packet, record.rdata, out) orelse return null;
            return if (isAddressName(name, from)) null else name;
        }
        if (record.rtype == DNS_TYPE_A and record.rdlen == 4 and by_address == null and
            std.mem.eql(u8, packet[record.rdata..][0..4], &from))
        {
            by_address = decodeName(packet, record.owner, out);
        }
    }
    const name = by_address orelse return null;
    return if (isAddressName(name, from)) null else name;
}

fn isAddressName(name: []const u8, ip: [4]u8) bool {
    var buf: [15]u8 = undefined;
    const dashed = std.fmt.bufPrint(&buf, "{d}-{d}-{d}-{d}", .{ ip[0], ip[1], ip[2], ip[3] }) catch unreachable;
    const end = std.mem.findScalar(u8, name, '.') orelse name.len;
    return std.mem.eql(u8, name[0..end], dashed);
}

/// The service types an mDNS reply lists in answer to `services_query`
/// (e.g. "_ipp._tcp.local"), one by one. Ends early at a malformed
/// record.
pub const ServiceTypes = struct {
    records: ?Records,
    owner_buf: [256]u8 = undefined,
    type_buf: [256]u8 = undefined,

    pub fn init(packet: []const u8) ServiceTypes {
        return .{ .records = Records.init(packet) catch null };
    }

    /// Valid until the next call.
    pub fn next(self: *ServiceTypes) ?[]const u8 {
        const records = if (self.records) |*r| r else return null;
        while (records.next() catch null) |record| {
            if (record.rtype != DNS_TYPE_PTR) continue;
            const owner = decodeName(records.packet, record.owner, &self.owner_buf) orelse continue;
            if (!std.ascii.eqlIgnoreCase(owner, "_services._dns-sd._udp.local")) continue;
            return decodeName(records.packet, record.rdata, &self.type_buf) orelse continue;
        }
        return null;
    }
};

/// The attributes a reply from `from` gives for its own services, such as
/// "md" = "Chromecast" of a "_googlecast._tcp.local", one by one (RFC
/// 6763 section 6). Those of a service it answers with for another host
/// are left out (see mayBeOwn). Ends early at a malformed record.
pub const Attributes = struct {
    records: ?Records,
    from: [4]u8,
    service_buf: [256]u8 = undefined,
    service: []const u8 = "",
    /// What is left of the current TXT record.
    text: []const u8 = "",

    /// Straight from the network: the value can hold any bytes, so
    /// compare it, never print it.
    pub const Attribute = struct { service: []const u8, key: []const u8, value: []const u8 };

    pub fn init(packet: []const u8, from: [4]u8) Attributes {
        return .{ .records = Records.init(packet) catch null, .from = from };
    }

    /// `service` is valid until the next call.
    pub fn next(self: *Attributes) ?Attribute {
        const records = if (self.records) |*r| r else return null;
        while (true) {
            while (self.text.len > 0) {
                const len = self.text[0];
                if (1 + @as(usize, len) > self.text.len) {
                    self.text = "";
                    break;
                }
                const string = self.text[1..][0..len];
                self.text = self.text[1 + @as(usize, len) ..];
                const equals = std.mem.findScalar(u8, string, '=') orelse continue;
                return .{ .service = self.service, .key = string[0..equals], .value = string[equals + 1 ..] };
            }
            const record = (records.next() catch null) orelse return null;
            if (record.rtype != DNS_TYPE_TXT) continue;
            if (!mayBeOwn(records.packet, record.owner, self.from)) continue;
            // The first label is the name people gave the device, often
            // not ASCII ("Anna’s MacBook"). The type is what follows it.
            const service = afterFirstLabel(records.packet, record.owner) orelse continue;
            self.service = decodeName(records.packet, service, &self.service_buf) orelse continue;
            self.text = records.packet[record.rdata..][0..record.rdlen];
        }
    }
};

/// Whether the service instance named at `instance` may be `from`'s own.
/// A host can answer for another, as a Bonjour Sleep Proxy does for a
/// sleeping Mac: its reply then points the instance (SRV) at a name whose
/// address is the Mac's, not the sender's. A reply without that address
/// says nothing either way, and counts for the sender.
fn mayBeOwn(packet: []const u8, instance: usize, from: [4]u8) bool {
    var services = Records.init(packet) catch return true;
    const target = while (services.next() catch null) |record| {
        // Priority, weight and port come before the target's name.
        if (record.rtype == DNS_TYPE_SRV and record.rdlen > 6 and sameName(packet, record.owner, instance)) {
            break record.rdata + 6;
        }
    } else return true;

    var addresses = Records.init(packet) catch return true;
    var elsewhere = false;
    while (addresses.next() catch null) |record| {
        if (record.rtype != DNS_TYPE_A or record.rdlen != 4 or !sameName(packet, record.owner, target)) continue;
        if (std.mem.eql(u8, packet[record.rdata..][0..4], &from)) return true;
        elsewhere = true;
    }
    return !elsewhere;
}

/// One resource record, as offsets into its packet.
const Record = struct {
    owner: usize,
    rtype: u16,
    rdata: usize,
    rdlen: u16,
};

/// Walks the records of a DNS reply, all sections in order, past its
/// questions.
const Records = struct {
    packet: []const u8,
    pos: usize,
    left: usize,

    fn init(packet: []const u8) error{Malformed}!Records {
        if (packet.len < DNS_HEADER_LEN) return error.Malformed;
        var pos: usize = DNS_HEADER_LEN;
        for (0..readU16(packet, 4)) |_| {
            pos = skipName(packet, pos) orelse return error.Malformed;
            pos += 4; // QTYPE, QCLASS
        }
        const count = @as(usize, readU16(packet, 6)) + readU16(packet, 8) + readU16(packet, 10);
        return .{ .packet = packet, .pos = pos, .left = count };
    }

    fn next(self: *Records) error{Malformed}!?Record {
        if (self.left == 0) return null;
        self.left -= 1;
        const owner = self.pos;
        const fixed = skipName(self.packet, owner) orelse return error.Malformed;
        if (fixed + 10 > self.packet.len) return error.Malformed;
        const rdlen = readU16(self.packet, fixed + 8);
        const rdata = fixed + 10;
        if (rdata + rdlen > self.packet.len) return error.Malformed;
        self.pos = rdata + rdlen;
        return .{ .owner = owner, .rtype = readU16(self.packet, fixed), .rdata = rdata, .rdlen = rdlen };
    }
};

fn readU16(packet: []const u8, pos: usize) u16 {
    return std.mem.readInt(u16, packet[pos..][0..2], .big);
}

/// Where the record after the name at `pos` starts, or null if the name
/// runs off the end of the packet.
fn skipName(packet: []const u8, start: usize) ?usize {
    var pos = start;
    while (pos < packet.len) {
        const len = packet[pos];
        if (len == 0) return pos + 1;
        if (len & 0xC0 == 0xC0) return if (pos + 2 <= packet.len) pos + 2 else null;
        if (len & 0xC0 != 0) return null;
        pos += 1 + len;
    }
    return null;
}

/// Where the second label of the name at `start` is, or null when the
/// name is empty or malformed.
fn afterFirstLabel(packet: []const u8, start: usize) ?usize {
    const label, const next = labelAt(packet, start) orelse return null;
    return if (label.len == 0) null else next;
}

/// The label at `start`, following compression pointers to it, and where
/// the one after it is. An empty label ends a name. Null when malformed.
fn labelAt(packet: []const u8, start: usize) ?struct { []const u8, usize } {
    var pos = start;
    for (0..MAX_JUMPS) |_| {
        if (pos >= packet.len) return null;
        const len = packet[pos];
        if (len & 0xC0 == 0xC0) {
            if (pos + 1 >= packet.len) return null;
            pos = (@as(usize, len & 0x3F) << 8) | packet[pos + 1];
            continue;
        }
        if (len & 0xC0 != 0 or pos + 1 + len > packet.len) return null;
        return .{ packet[pos + 1 ..][0..len], pos + 1 + len };
    }
    return null;
}

/// Whether the names at `a` and `b` are the same. Compared as they are on
/// the wire: decodeName refuses the first label of many instance names.
fn sameName(packet: []const u8, a: usize, b: usize) bool {
    var x = a;
    var y = b;
    // A name is at most 255 bytes, so 128 labels; one that points back
    // into itself would otherwise never end.
    for (0..128) |_| {
        const first, const next_x = labelAt(packet, x) orelse return false;
        const second, const next_y = labelAt(packet, y) orelse return false;
        if (!std.ascii.eqlIgnoreCase(first, second)) return false;
        if (first.len == 0) return true;
        x = next_x;
        y = next_y;
    }
    return false;
}

/// Most compression pointers one name may follow. A name pointing back
/// at itself would otherwise loop forever.
const MAX_JUMPS = 16;

/// The dotted name at `start`, following compression pointers. Null for
/// a malformed name, an empty one, or one with a character outside
/// printable ASCII: names end up on a terminal, so an escape sequence
/// must not get through.
fn decodeName(packet: []const u8, start: usize, out: *[256]u8) ?[]const u8 {
    var pos = start;
    var len: usize = 0;
    var jumps: usize = 0;
    while (true) {
        if (pos >= packet.len) return null;
        const label_len = packet[pos];
        if (label_len == 0) break;
        if (label_len & 0xC0 == 0xC0) {
            if (pos + 1 >= packet.len or jumps == MAX_JUMPS) return null;
            jumps += 1;
            pos = (@as(usize, label_len & 0x3F) << 8) | packet[pos + 1];
            continue;
        }
        if (label_len & 0xC0 != 0) return null;
        const label_start = pos + 1;
        const label_end = label_start + label_len;
        if (label_end > packet.len) return null;
        const dot: usize = @intFromBool(len > 0);
        if (len + dot + label_len > out.len) return null;
        if (dot == 1) out[len] = '.';
        len += dot;
        for (packet[label_start..label_end]) |char| {
            if (char < 32 or char > 126) return null;
            out[len] = char;
            len += 1;
        }
        pos = label_end;
    }
    if (len == 0) return null;
    return out[0..len];
}
