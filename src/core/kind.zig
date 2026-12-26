//! What kind of device a host is (`host_detail.kind`), worked out from
//! what the scan hears anyway: the services it announces, its name and
//! its manufacturer. No packet is sent and nothing is waited for.
//!
//! No answer is better than a wrong one, so a sign that fits several
//! kinds is left out, however common it is. Everything here comes from
//! the network, so it is only ever compared with known values.

const std = @import("std");

/// The ids are part of the --json protocol: never rename one. More may
/// be added.
pub const Kind = enum {
    router,
    computer,
    phone,
    tablet,
    tv,
    speaker,
    console,
    camera,
    nas,
    printer,
    home,
};

/// What a host said about itself during the sweep, gathered reply by
/// reply.
pub const Announced = struct {
    /// From an SSDP reply, which is always about the device itself.
    ssdp: ?Kind = null,
    /// From the service types it listed. A list may not be its own:
    /// some TVs repeat every type they have heard on the network.
    services: std.EnumSet(Kind) = .empty,

    pub fn heardSsdp(self: *Announced, reply: []const u8) void {
        if (self.ssdp == null) self.ssdp = fromSsdp(reply);
    }

    pub fn heardService(self: *Announced, service: []const u8) void {
        if (fromServiceType(service)) |kind| self.services.insert(kind);
    }

    /// Service types that point to several kinds of device say nothing,
    /// since the list is then likely repeated from others. Only `home`
    /// goes with another kind: a TV can be a HomeKit accessory.
    fn best(self: Announced) ?Kind {
        if (self.ssdp) |kind| return kind;
        var kinds = self.services;
        if (kinds.count() > 1) kinds.remove(.home);
        if (kinds.count() != 1) return null;
        var only = kinds.iterator();
        return only.next();
    }
};

const Sign = struct { []const u8, Kind };

/// What a host's own announcements say beats what its name suggests,
/// and both beat its manufacturer, since most of those make many kinds
/// of device.
pub fn of(announced: Announced, hostname: ?[]const u8, vendor: ?[]const u8) ?Kind {
    if (announced.best()) |kind| return kind;
    if (hostname) |name| {
        if (fromHostname(name)) |kind| return kind;
    }
    return fromVendor(vendor orelse return null);
}

/// mDNS service types only one kind of device announces. Left out on
/// purpose: `_ipp` (a Mac sharing its printer announces it too),
/// `_googlecast` and `_airplay` (TVs and speakers alike), `_matter`
/// (Echo speakers too), `_smb` and `_ssh` (computers, NASes and
/// routers).
const service_types = [_]Sign{
    .{ "_androidtvremote2", .tv },
    .{ "_viziocast", .tv },
    .{ "_sonos", .speaker },
    .{ "_axis-video", .camera },
    .{ "_adisk", .nas }, // Time Machine backups
    .{ "_rfb", .computer }, // screen sharing
    .{ "_nvstream", .computer },
    .{ "_pdl-datastream", .printer },
    .{ "_uscan", .printer },
    .{ "_uscans", .printer },
    .{ "_scanner", .printer },
    .{ "_hap", .home }, // HomeKit accessories
    .{ "_hue", .home },
    .{ "_esphomelib", .home },
    .{ "_shelly", .home },
};

/// The kind a service type such as "_hap._tcp.local" stands for.
fn fromServiceType(service: []const u8) ?Kind {
    const end = std.mem.findScalar(u8, service, '.') orelse service.len;
    for (service_types) |sign| {
        if (std.ascii.eqlIgnoreCase(service[0..end], sign[0])) return sign[1];
    }
    return null;
}

/// Parts of an SSDP search target that name one kind of device. Left
/// out on purpose: `MediaRenderer` (TVs, speakers and receivers) and
/// DIAL (game consoles too).
const search_targets = [_]Sign{
    .{ ":device:InternetGatewayDevice:", .router },
    .{ "roku:ecp", .tv },
    .{ ":samsung.com:device:RemoteControlReceiver:", .tv },
    .{ ":lge-com:service:webos-second-screen:", .tv },
    .{ ":device:ZonePlayer:", .speaker },
    .{ ":device:DigitalSecurityCamera:", .camera },
    .{ ":device:Printer:", .printer },
};

/// The kind an SSDP search reply stands for, from its `ST` header, or
/// from the header only a Hue bridge sends.
fn fromSsdp(reply: []const u8) ?Kind {
    var lines = std.mem.splitSequence(u8, reply, "\r\n");
    while (lines.next()) |line| {
        const colon = std.mem.findScalar(u8, line, ':') orelse continue;
        const name = std.mem.trim(u8, line[0..colon], " ");
        if (std.ascii.eqlIgnoreCase(name, "hue-bridgeid")) return .home;
        if (!std.ascii.eqlIgnoreCase(name, "ST")) continue;
        for (search_targets) |sign| {
            if (std.ascii.findIgnoreCase(line[colon + 1 ..], sign[0]) != null) return sign[1];
        }
    }
    return null;
}

/// Whole words of a hostname that systems put there by default
/// ("Annas-iPhone") or that people name a device after.
const name_words = [_]Sign{
    .{ "iPhone", .phone },
    .{ "iPad", .tablet },
    .{ "MacBook", .computer },
    .{ "MBP", .computer },
    .{ "iMac", .computer },
    .{ "Macmini", .computer },
    .{ "PS4", .console },
    .{ "PS5", .console },
    .{ "Xbox", .console },
    .{ "XboxOne", .console },
    .{ "HomePod", .speaker },
    .{ "DiskStation", .nas },
    .{ "NAS", .nas },
    .{ "printer", .printer },
};

/// Names made of a fixed start and part of the MAC address or a random
/// id: Windows computers, then HP, Brother and Epson printers.
const name_starts = [_]Sign{
    .{ "DESKTOP-", .computer },
    .{ "LAPTOP-", .computer },
    .{ "NPI", .printer },
    .{ "BRW", .printer },
    .{ "BRN", .printer },
    .{ "EPSON", .printer },
};

fn fromHostname(hostname: []const u8) ?Kind {
    // Only the host's own label: a domain such as nas.example says
    // nothing about the computers in it.
    const end = std.mem.findScalar(u8, hostname, '.') orelse hostname.len;
    const name = hostname[0..end];
    // Whole words, or "philipadams" would be an iPad.
    var words = std.mem.tokenizeAny(u8, name, "-_ ");
    while (words.next()) |word| {
        for (name_words) |sign| {
            if (std.ascii.eqlIgnoreCase(word, sign[0])) return sign[1];
        }
    }
    for (name_starts) |sign| {
        if (std.ascii.startsWithIgnoreCase(name, sign[0]) and isId(name[sign[0].len..])) return sign[1];
    }
    return null;
}

/// At least six letters and digits, as in "DESKTOP-4F2K9QX".
fn isId(text: []const u8) bool {
    if (text.len < 6) return false;
    for (text) |char| {
        if (!std.ascii.isAlphanumeric(char)) return false;
    }
    return true;
}

/// Manufacturers whose network devices are nearly all of one kind, as
/// the start of their name in the OUI database.
const vendors = [_]Sign{
    .{ "Roku", .tv },
    .{ "Sonos", .speaker },
    .{ "Nintendo", .console },
    .{ "Sony Interactive", .console },
    .{ "Axis Communications", .camera },
    .{ "Hangzhou Hikvision", .camera },
    .{ "Reolink", .camera },
    .{ "Synology", .nas },
    .{ "QNAP", .nas },
    .{ "Raspberry Pi", .computer },
    .{ "VMware", .computer },
    .{ "Brother Industries", .printer },
    .{ "Lexmark", .printer },
    .{ "Seiko Epson", .printer },
    .{ "Espressif", .home },
    .{ "Philips Lighting", .home },
    .{ "Shelly", .home },
    .{ "Signify", .home },
    .{ "Tuya", .home },
};

fn fromVendor(vendor: []const u8) ?Kind {
    for (vendors) |sign| {
        if (std.ascii.startsWithIgnoreCase(vendor, sign[0])) return sign[1];
    }
    return null;
}
