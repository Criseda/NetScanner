const std = @import("std");
const kind = @import("core").kind;
const Kind = kind.Kind;

fn expectServices(expected: ?Kind, services: []const []const u8) !void {
    var announced: kind.Announced = .{};
    for (services) |service| announced.heardService(service);
    try std.testing.expectEqual(expected, kind.of(announced, null, null));
}

fn expectSsdp(expected: ?Kind, reply: []const u8) !void {
    var announced: kind.Announced = .{};
    announced.heardSsdp(reply);
    try std.testing.expectEqual(expected, kind.of(announced, null, null));
}

fn expectNamed(expected: ?Kind, hostname: ?[]const u8, vendor: ?[]const u8) !void {
    try std.testing.expectEqual(expected, kind.of(.{}, hostname, vendor));
}

test "service types only one kind of device announces" {
    try expectServices(.tv, &.{"_androidtvremote2._tcp.local"});
    try expectServices(.home, &.{"_HAP._tcp.local"});
    try expectServices(.printer, &.{ "_ipp._tcp.local", "_uscan._tcp.local", "_pdl-datastream._tcp.local" });
    // Announced by several kinds, or only a part of a known type.
    try expectServices(null, &.{ "_googlecast._tcp.local", "_airplay._tcp.local", "_ipp._tcp.local", "_happy._tcp.local", "", "." });
    // An Echo speaker, as seen on a real network.
    try expectServices(null, &.{ "_matter._tcp.local", "_spotify-connect._tcp.local" });
}

test "a list that points to several kinds is not the host's own" {
    try expectServices(null, &.{ "_androidtvremote2._tcp.local", "_adisk._tcp.local", "_hap._tcp.local" });
    // A TV that is a HomeKit accessory as well is one device.
    try expectServices(.tv, &.{ "_hap._tcp.local", "_androidtvremote2._tcp.local" });
}

test "a type that does not go with the media services is repeated" {
    // A TV that heard one printer, and one that is a HomeKit accessory.
    try expectServices(null, &.{ "_googlecast._tcp.local", "_pdl-datastream._tcp.local" });
    try expectServices(null, &.{ "_sonos._tcp.local", "_googlecast._tcp.local" });
    try expectServices(null, &.{ "_airplay._tcp.local", "_hap._tcp.local" });
    try expectServices(.tv, &.{ "_googlecast._tcp.local", "_androidtvremote2._tcp.local" });
    try expectServices(.speaker, &.{ "_airplay._tcp.local", "_sonos._tcp.local" });
    try expectServices(.computer, &.{ "_airplay._tcp.local", "_rfb._tcp.local" });
}

test "SSDP replies" {
    try expectSsdp(.router, "HTTP/1.1 200 OK\r\nst: urn:schemas-upnp-org:device:InternetGatewayDevice:2\r\n\r\n");
    try expectSsdp(.tv, "HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=60\r\nST: roku:ecp\r\n\r\n");
    try expectSsdp(.home, "HTTP/1.1 200 OK\r\nhue-bridgeid: 001788FFFE000000\r\n\r\n");
    try expectSsdp(null, "HTTP/1.1 200 OK\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n");
    // Only the ST header counts, not the same text elsewhere.
    try expectSsdp(null, "HTTP/1.1 200 OK\r\nX: a:device:Printer:1\r\n\r\n");
    try expectSsdp(null, "");
    try expectSsdp(null, ":\r\nST");
}

test "hostnames" {
    try expectNamed(.phone, "Annas-iPhone.local", null);
    try expectNamed(.computer, "DESKTOP-4F2K9QX", null);
    for ([_][]const u8{ "BRW0123456789AB", "brn0123456789ab.lan", "NPI1A2B3C", "EPSON1A2B3C" }) |name| {
        try expectNamed(.printer, name, null);
    }
    // Not words of their own, too short, or in the domain.
    for ([_][]const u8{ "philipadams", "brno", "brwilliams", "npinetworks", "epsonia", "BRW012345", "desktop-1", "host.nas", "", "-" }) |name| {
        try expectNamed(null, name, null);
    }
}

test "SSDP beats names, names beat service types, and those beat manufacturers" {
    // SSDP speaks for the device itself, so it beats service types: a
    // router with a disk for backups is a router.
    var router: kind.Announced = .{};
    router.heardService("_adisk._tcp.local");
    router.heardSsdp("HTTP/1.1 200 OK\r\nST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n\r\n");
    try std.testing.expectEqual(Kind.router, kind.of(router, "Annas-iPhone", "Sonos, Inc.").?);
    // A Mac that takes backups, or runs Homebridge, is still a computer.
    for ([_][]const u8{ "_adisk._tcp.local", "_hap._tcp.local" }) |service| {
        var mac: kind.Announced = .{};
        mac.heardService(service);
        try std.testing.expectEqual(Kind.computer, kind.of(mac, "office-imac", null).?);
    }
    var bridge: kind.Announced = .{};
    bridge.heardService("_hap._tcp.local");
    try std.testing.expectEqual(Kind.home, kind.of(bridge, "attic", "Raspberry Pi Trading Ltd").?);
    try expectNamed(.computer, "office-imac", "Espressif Inc.");
    try expectNamed(.nas, "attic", "Synology Incorporated");
    try expectNamed(null, "attic", "Apple, Inc.");
    try expectNamed(null, null, null);
}
