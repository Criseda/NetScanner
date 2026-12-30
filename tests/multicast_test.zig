const std = @import("std");
const multicast = @import("core").multicast;
const c_bindings = @import("bindings");

test "services_query asks for _services._dns-sd._udp.local PTR" {
    const expected = [_]u8{ 0x4E, 0x53, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 } ++
        [_]u8{9} ++ "_services" ++ [_]u8{7} ++ "_dns-sd" ++ [_]u8{4} ++ "_udp" ++ [_]u8{5} ++ "local" ++
        [_]u8{ 0, 0, 12, 0, 1 };
    try std.testing.expectEqualSlices(u8, expected, multicast.services_query);
}

test "ssdp_search is a well-formed M-SEARCH for everything" {
    try std.testing.expect(std.mem.startsWith(u8, multicast.ssdp_search, "M-SEARCH * HTTP/1.1\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, multicast.ssdp_search, "ST: ssdp:all\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, multicast.ssdp_search, "MAN: \"ssdp:discover\"\r\n") != null);
    try std.testing.expect(std.mem.endsWith(u8, multicast.ssdp_search, "\r\n\r\n"));
}

test "reverseQuery names the address backwards under in-addr.arpa" {
    var buf: [64]u8 = undefined;
    const query = multicast.reverseQuery(&buf, .{ 192, 168, 1, 10 });
    const expected = [_]u8{ 0x4E, 0x54, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 } ++
        [_]u8{2} ++ "10" ++ [_]u8{1} ++ "1" ++ [_]u8{3} ++ "168" ++ [_]u8{3} ++ "192" ++
        [_]u8{7} ++ "in-addr" ++ [_]u8{4} ++ "arpa" ++ [_]u8{ 0, 0, 12, 0, 1 };
    try std.testing.expectEqualSlices(u8, expected, query);
    // The longest address still fits the buffer.
    _ = multicast.reverseQuery(&buf, .{ 255, 255, 255, 255 });
}

test "classify tells SSDP and DNS replies from everything else" {
    try std.testing.expectEqual(multicast.Kind.ssdp, multicast.classify("HTTP/1.1 200 OK\r\nST: upnp:rootdevice\r\n\r\n").?);
    try std.testing.expectEqual(multicast.Kind.ssdp, multicast.classify("http/1.1 200 ok\r\n\r\n").?);
    const response = [_]u8{ 0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    try std.testing.expectEqual(multicast.Kind.mdns, multicast.classify(&response).?);
    // A query (QR clear) proves nothing about the sender's state.
    try std.testing.expect(multicast.classify(multicast.services_query) == null);
    try std.testing.expect(multicast.classify(multicast.ssdp_search) == null);
    try std.testing.expect(multicast.classify("short") == null);
    try std.testing.expect(multicast.classify("") == null);
}

/// An mDNS response header with the given section counts.
fn header(qd: u8, an: u8, ar: u8) [12]u8 {
    return .{ 0, 0, 0x84, 0, 0, qd, 0, an, 0, 0, 0, ar };
}

test "hostName reads the answer to a reverse query" {
    const packet = header(1, 1, 0) ++
        // Question: 10.1.168.192.in-addr.arpa PTR IN (offset 12)
        [_]u8{2} ++ "10" ++ [_]u8{1} ++ "1" ++ [_]u8{3} ++ "168" ++ [_]u8{3} ++ "192" ++
        [_]u8{7} ++ "in-addr" ++ [_]u8{4} ++ "arpa" ++ [_]u8{ 0, 0, 12, 0, 1 } ++
        // Answer: owner points at the question's name, PTR -> printer.local
        [_]u8{ 0xC0, 12, 0, 12, 0x80, 1, 0, 0, 0, 120, 0, 15 } ++
        [_]u8{7} ++ "printer" ++ [_]u8{5} ++ "local" ++ [_]u8{0};
    var out: [256]u8 = undefined;
    try std.testing.expectEqualStrings("printer.local", multicast.hostName(packet, .{ 192, 168, 1, 10 }, &out).?);
    // The same answer names nobody at another address.
    try std.testing.expect(multicast.hostName(packet, .{ 192, 168, 1, 11 }, &out) == null);
}

test "hostName reads the owner of the sender's address record" {
    const packet = header(0, 1, 1) ++
        // Answer: _services._dns-sd._udp.local PTR _ipp._tcp.local (name at offset 12, "local" at 35)
        [_]u8{9} ++ "_services" ++ [_]u8{7} ++ "_dns-sd" ++ [_]u8{4} ++ "_udp" ++ [_]u8{5} ++ "local" ++ [_]u8{0} ++
        [_]u8{ 0, 12, 0, 1, 0, 0, 0, 120, 0, 12 } ++
        [_]u8{4} ++ "_ipp" ++ [_]u8{4} ++ "_tcp" ++ [_]u8{ 0xC0, 35 } ++
        // Additional: tv.local A 192.168.1.20, "local" compressed (offset 35)
        [_]u8{2} ++ "tv" ++ [_]u8{ 0xC0, 35 } ++ [_]u8{ 0, 1, 0x80, 1, 0, 0, 0, 120, 0, 4, 192, 168, 1, 20 };
    var out: [256]u8 = undefined;
    try std.testing.expectEqualStrings("tv.local", multicast.hostName(packet, .{ 192, 168, 1, 20 }, &out).?);
    try std.testing.expect(multicast.hostName(packet, .{ 192, 168, 1, 21 }, &out) == null);
}

test "hostName takes no address for a name" {
    // "10-0-0-1.local A 10.0.0.1", as some smart TVs' software answers.
    const packet = header(0, 1, 0) ++ [_]u8{8} ++ "10-0-0-1" ++ [_]u8{5} ++ "local" ++ [_]u8{0} ++
        [_]u8{ 0, 1, 0, 1, 0, 0, 0, 120, 0, 4, 10, 0, 0, 1 };
    var out: [256]u8 = undefined;
    try std.testing.expect(multicast.hostName(packet, .{ 10, 0, 0, 1 }, &out) == null);
}

test "hostName rejects malformed and hostile names" {
    var out: [256]u8 = undefined;
    const from = [4]u8{ 10, 0, 0, 1 };
    // A name that points at itself.
    const loop = header(0, 1, 0) ++ [_]u8{ 0xC0, 12, 0, 1, 0, 1, 0, 0, 0, 120, 0, 4, 10, 0, 0, 1 };
    try std.testing.expect(multicast.hostName(&loop, from, &out) == null);
    // An escape character in the name, for a terminal to obey.
    const escape = header(0, 1, 0) ++ [_]u8{ 3, 'a', 0x1B, 'b', 0, 0, 1, 0, 1, 0, 0, 0, 120, 0, 4, 10, 0, 0, 1 };
    try std.testing.expect(multicast.hostName(&escape, from, &out) == null);
    // A record running past the end of the packet.
    const truncated = header(0, 1, 0) ++ [_]u8{ 1, 'a', 0, 0, 1, 0, 1, 0, 0, 0, 120, 0, 4, 10 };
    try std.testing.expect(multicast.hostName(&truncated, from, &out) == null);
    try std.testing.expect(multicast.hostName("", from, &out) == null);
}

test "localAddress finds no attached subnet for loopback or TEST-NET-1" {
    // Loopback interfaces are skipped, and 192.0.2.0/24 is never assigned.
    try std.testing.expect(c_bindings.MulticastSocket.localAddress(.{ 127, 0, 0, 1 }, .{ 127, 0, 0, 254 }) == null);
    try std.testing.expect(c_bindings.MulticastSocket.localAddress(.{ 192, 0, 2, 1 }, .{ 192, 0, 2, 254 }) == null);
}

test "a discovery socket opens, times out quietly and closes" {
    const socket = c_bindings.MulticastSocket.open(.{ 127, 0, 0, 1 }) orelse return error.SkipZigTest;
    defer socket.close();
    var buf: [512]u8 = undefined;
    try std.testing.expect((try socket.recv(10, &buf)) == null);
}

test "ServiceTypes lists what a reply announces" {
    const services = [_]u8{9} ++ "_services" ++ [_]u8{7} ++ "_dns-sd" ++ [_]u8{4} ++ "_udp" ++ [_]u8{5} ++ "local" ++ [_]u8{0};
    const packet = header(0, 2, 1) ++
        // _services._dns-sd._udp.local PTR _ipp._tcp.local (name at offset 12, "local" at 35)
        services ++ [_]u8{ 0, 12, 0, 1, 0, 0, 0, 120, 0, 12 } ++ [_]u8{4} ++ "_ipp" ++ [_]u8{4} ++ "_tcp" ++ [_]u8{ 0xC0, 35 } ++
        // The same owner, compressed, PTR _hap._tcp.local
        [_]u8{ 0xC0, 12, 0, 12, 0, 1, 0, 0, 0, 120, 0, 12 } ++ [_]u8{4} ++ "_hap" ++ [_]u8{4} ++ "_tcp" ++ [_]u8{ 0xC0, 35 } ++
        // Another owner's PTR record is no announcement.
        [_]u8{2} ++ "tv" ++ [_]u8{ 0xC0, 35 } ++ [_]u8{ 0, 12, 0, 1, 0, 0, 0, 120, 0, 2, 0xC0, 12 };
    var types = multicast.ServiceTypes.init(packet);
    try std.testing.expectEqualStrings("_ipp._tcp.local", types.next().?);
    try std.testing.expectEqualStrings("_hap._tcp.local", types.next().?);
    try std.testing.expect(types.next() == null);

    // Cut anywhere, it stops instead of reading past the end.
    for (0..packet.len) |len| {
        var cut = multicast.ServiceTypes.init(packet[0..len]);
        while (cut.next()) |_| {}
    }
}

test "Attributes reads what a reply says of its services" {
    const packet = header(0, 1, 1) ++
        // _airplay._tcp.local PTR Anna’s Mac._airplay._tcp.local (type at offset 12, instance at 43)
        [_]u8{8} ++ "_airplay" ++ [_]u8{4} ++ "_tcp" ++ [_]u8{5} ++ "local" ++ [_]u8{0} ++
        [_]u8{ 0, 12, 0, 1, 0, 0, 0, 120, 0, 15 } ++ [_]u8{12} ++ "Anna’s Mac" ++ [_]u8{ 0xC0, 12 } ++
        // Its TXT record: a string without "=", then two attributes.
        [_]u8{ 0xC0, 43, 0, 16, 0, 1, 0, 0, 0, 120, 0, 21 } ++
        [_]u8{4} ++ "flag" ++ [_]u8{11} ++ "model=Mac16" ++ [_]u8{3} ++ "a==";
    var attributes = multicast.Attributes.init(packet, .{ 192, 168, 1, 30 });
    const model = attributes.next().?;
    // The name before the type need not be ASCII.
    try std.testing.expectEqualStrings("_airplay._tcp.local", model.service);
    try std.testing.expectEqualStrings("model", model.key);
    try std.testing.expectEqualStrings("Mac16", model.value);
    const other = attributes.next().?;
    try std.testing.expectEqualStrings("a", other.key);
    try std.testing.expectEqualStrings("=", other.value);
    try std.testing.expect(attributes.next() == null);

    // Cut anywhere, or with any byte changed, it stops instead of
    // reading past the end or looping.
    var damaged = packet[0..packet.len].*;
    for (0..packet.len) |i| {
        var cut = multicast.Attributes.init(packet[0..i], .{ 192, 168, 1, 30 });
        while (cut.next()) |_| {}
        for ([_]u8{ 0, 0x3F, 0xC0, 0xFF }) |byte| {
            damaged[i] = byte;
            var changed = multicast.Attributes.init(&damaged, .{ 192, 168, 1, 30 });
            while (changed.next()) |_| {}
        }
        damaged[i] = packet[i];
    }
}

test "Attributes leaves out a service the sender answers with for another host" {
    const packet = header(0, 1, 2) ++
        // Anna’s Mac._airplay._tcp.local TXT (name at offset 12, "local" at 39)
        [_]u8{12} ++ "Anna’s Mac" ++ [_]u8{8} ++ "_airplay" ++ [_]u8{4} ++ "_tcp" ++ [_]u8{5} ++ "local" ++ [_]u8{0} ++
        [_]u8{ 0, 16, 0, 1, 0, 0, 0, 120, 0, 12 } ++ [_]u8{11} ++ "model=Mac16" ++
        // The same instance SRV port 7000 on mac.local (at offset 86)
        [_]u8{ 0xC0, 12, 0, 33, 0x80, 1, 0, 0, 0, 120, 0, 12 } ++ [_]u8{ 0, 0, 0, 0, 0x1B, 0x58 } ++
        [_]u8{3} ++ "mac" ++ [_]u8{ 0xC0, 39 } ++
        // mac.local A 192.168.1.30
        [_]u8{ 0xC0, 86, 0, 1, 0x80, 1, 0, 0, 0, 120, 0, 4, 192, 168, 1, 30 };
    var own = multicast.Attributes.init(packet, .{ 192, 168, 1, 30 });
    try std.testing.expectEqualStrings("Mac16", own.next().?.value);
    // Sent by a sleep proxy, it says nothing about the proxy.
    var proxied = multicast.Attributes.init(packet, .{ 192, 168, 1, 31 });
    try std.testing.expect(proxied.next() == null);
    // Without the address, it cannot be told apart from the sender's own.
    var bare = packet[0 .. packet.len - 16].*;
    bare[11] = 1;
    var unknown = multicast.Attributes.init(&bare, .{ 192, 168, 1, 31 });
    try std.testing.expectEqualStrings("Mac16", unknown.next().?.value);

    // Cut anywhere, or with any byte changed, matching the records neither
    // reads past the end nor loops.
    var damaged = packet[0..packet.len].*;
    for (0..packet.len) |i| {
        var cut = multicast.Attributes.init(packet[0..i], .{ 192, 168, 1, 31 });
        while (cut.next()) |_| {}
        for ([_]u8{ 0, 0x0C, 0x3F, 0x56, 0xC0, 0xFF }) |byte| {
            damaged[i] = byte;
            var changed = multicast.Attributes.init(&damaged, .{ 192, 168, 1, 31 });
            while (changed.next()) |_| {}
        }
        damaged[i] = packet[i];
    }
}

test "model_queries ask who casts and who takes AirPlay" {
    for (multicast.model_queries, [_][]const u8{ "_googlecast", "_airplay" }) |query, service| {
        try std.testing.expect(std.mem.startsWith(u8, query.service, service));
        try std.testing.expect(std.mem.indexOf(u8, query.packet, service) != null);
        try std.testing.expect(std.mem.endsWith(u8, query.packet, "\x05local\x00\x00\x0c\x00\x01"));
    }
}
