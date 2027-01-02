//! What kind of device a host is (`host_detail.kind`), worked out from
//! what the scan hears: the services it announces, the model it gives
//! for them, its name and its manufacturer. Only the model is asked for
//! (multicast.model_queries), and nothing is waited for. The router this
//! computer uses is known without any of it (see default_route.zig).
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
    /// From the model it gives for its own AirPlay.
    airplay: ?Kind = null,
    /// From what its own Google Cast can do, and whether its model is a
    /// smart display.
    cast: ?Kind = null,
    display: bool = false,
    /// Offers Spotify Connect, and Amazon's service for Fire TVs.
    spotify: bool = false,
    fire_tv: bool = false,
    /// What the host can be, given the media services it listed.
    possible: std.EnumSet(Kind) = .full,

    pub fn heardSsdp(self: *Announced, reply: []const u8) void {
        if (self.ssdp == null) self.ssdp = fromSsdp(reply);
    }

    pub fn heardService(self: *Announced, service: []const u8) void {
        if (fromServiceType(service)) |kind| self.services.insert(kind);
        if (isType(service, "_spotify-connect")) self.spotify = true;
        if (isType(service, "_amzn-wplay")) self.fire_tv = true;
        for (media_types) |media| {
            if (isType(service, media[0])) self.possible.setIntersection(.initMany(media[1]));
        }
    }

    /// An attribute of a service the host offers itself, from its TXT
    /// record.
    pub fn heardAttribute(self: *Announced, service: []const u8, key: []const u8, value: []const u8) void {
        if (isType(service, "_airplay") and std.ascii.eqlIgnoreCase(key, "model")) {
            if (self.airplay == null) self.airplay = fromAirPlayModel(value);
        }
        if (!isType(service, "_googlecast")) return;
        if (std.ascii.eqlIgnoreCase(key, "ca")) {
            if (self.cast == null) self.cast = fromCastAbilities(value);
        } else if (std.ascii.eqlIgnoreCase(key, "md")) {
            for (smart_displays) |name| {
                if (std.ascii.findIgnoreCase(value, name) != null) self.display = true;
            }
        }
    }

    /// A smart display is a speaker with a screen, as an Echo Show is.
    fn fromModel(self: Announced) ?Kind {
        if (self.display) return .speaker;
        return self.cast orelse self.airplay;
    }

    /// Service types that point to several kinds of device say nothing,
    /// since the list is then likely repeated from others. Only `home`
    /// goes with another kind: a TV can be a HomeKit accessory. Nor does
    /// a type that does not go with the media services beside it.
    fn fromServices(self: Announced) ?Kind {
        var kinds = self.services;
        if (kinds.count() > 1) kinds.remove(.home);
        if (kinds.count() != 1) return null;
        var only = kinds.iterator();
        const kind = only.next().?;
        return if (self.possible.contains(kind)) kind else null;
    }
};

const Sign = struct { []const u8, Kind };

/// An SSDP reply is surest. A name beats the service types, since a
/// computer can offer what other devices are made for: a Mac that takes
/// Time Machine backups is no NAS, and one that runs Homebridge is no
/// smart home device. It beats the model too, since a computer can run
/// a receiver that calls itself an Apple TV. The manufacturer comes
/// last, since most make many kinds of device.
pub fn of(announced: Announced, hostname: ?[]const u8, vendor: ?[]const u8) ?Kind {
    if (announced.ssdp) |kind| return kind;
    if (hostname) |name| {
        if (fromHostname(name)) |kind| return kind;
    }
    if (announced.fromModel()) |kind| return kind;
    if (announced.fromServices()) |kind| return kind;
    const maker = vendor orelse return null;
    // Amazon makes many kinds of device. Those that offer Spotify Connect
    // are Echo speakers, some with a screen, and maybe Fire TVs.
    if (std.ascii.startsWithIgnoreCase(maker, "Amazon") and announced.spotify and !announced.fire_tv) return .speaker;
    return fromVendor(maker);
}

/// Parts of the Google Cast models that are smart displays.
const smart_displays = [_][]const u8{ "Nest Hub", "Home Hub", "Smart Display" };

/// The kind the `ca` attribute of Google Cast stands for: a number whose
/// bits say what the device can do. With a picture it is a TV, or a
/// stick or box on one; with sound alone, a speaker. A group of speakers
/// says nothing, since a TV can answer for one.
fn fromCastAbilities(value: []const u8) ?Kind {
    const video_out = 1;
    const audio_out = 4;
    const group = 32;
    const abilities = std.fmt.parseInt(u32, value, 10) catch return null;
    if (abilities & group != 0) return null;
    if (abilities & video_out != 0) return .tv;
    return if (abilities & audio_out != 0) .speaker else null;
}

/// The kind an AirPlay model such as "AppleTV14,1" stands for. Other
/// makers' models are not listed: they put any text there.
fn fromAirPlayModel(model: []const u8) ?Kind {
    for (apple_models) |sign| {
        if (!std.mem.startsWith(u8, model, sign[0])) continue;
        const rest = model[sign[0].len..];
        // Or a "Mackie" speaker would be a "Mac".
        if (rest.len > 0 and std.ascii.isDigit(rest[0])) return sign[1];
    }
    return null;
}

const apple_models = [_]Sign{
    .{ "AppleTV", .tv },
    .{ "AudioAccessory", .speaker }, // HomePod
    .{ "Mac", .computer },
    .{ "MacBookPro", .computer },
    .{ "MacBookAir", .computer },
    .{ "MacBook", .computer },
    .{ "Macmini", .computer },
    .{ "MacPro", .computer },
    .{ "iMac", .computer },
};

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

/// Media services, and the listed kinds of device that offer them. One
/// beside a printer's service type means a TV that repeats the printer's.
const media_types = [_]struct { []const u8, []const Kind }{
    .{ "_googlecast", &.{.tv} },
    .{ "_airplay", &.{ .tv, .speaker, .computer } },
};

/// The kind a service type such as "_hap._tcp.local" stands for.
fn fromServiceType(service: []const u8) ?Kind {
    for (service_types) |sign| {
        if (isType(service, sign[0])) return sign[1];
    }
    return null;
}

/// Whether `service`, such as "_hap._tcp.local", is of type `name`.
fn isType(service: []const u8, name: []const u8) bool {
    const end = std.mem.findScalar(u8, service, '.') orelse service.len;
    return std.ascii.eqlIgnoreCase(service[0..end], name);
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

/// Names Windows makes up: a fixed start and a random id.
const name_starts = [_]Sign{
    .{ "DESKTOP-", .computer },
    .{ "LAPTOP-", .computer },
};

/// Names of HP, Brother and Epson printers: a fixed start and this many
/// hex digits of the MAC address. Any letters would not do, or
/// "brwilliams" would be a printer.
const printer_names = [_]struct { []const u8, usize }{
    .{ "NPI", 6 },
    .{ "BRW", 12 },
    .{ "BRN", 12 },
    .{ "EPSON", 6 },
};

fn fromHostname(hostname: []const u8) ?Kind {
    // Only the host's own label: a domain such as nas.example says
    // nothing about the computers in it.
    const end = std.mem.findScalar(u8, hostname, '.') orelse hostname.len;
    const name = hostname[0..end];
    // Whole words, or "philipadams" would be an iPad.
    var words = std.mem.tokenizeAny(u8, name, "-_ ");
    var first = true;
    while (words.next()) |word| : (first = false) {
        // "Annas-Mac-mini", but not "mac-001122", a name some routers
        // make up from a MAC address.
        if (!first and std.ascii.eqlIgnoreCase(word, "Mac")) return .computer;
        for (name_words) |sign| {
            if (std.ascii.eqlIgnoreCase(word, sign[0])) return sign[1];
        }
    }
    for (name_starts) |sign| {
        if (std.ascii.startsWithIgnoreCase(name, sign[0]) and isId(name[sign[0].len..])) return sign[1];
    }
    for (printer_names) |printer| {
        if (std.ascii.startsWithIgnoreCase(name, printer[0]) and isHex(name[printer[0].len..], printer[1])) return .printer;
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

fn isHex(text: []const u8, digits: usize) bool {
    if (text.len != digits) return false;
    for (text) |char| {
        if (!std.ascii.isHex(char)) return false;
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
    .{ "Swann communications", .camera },
    .{ "Zhejiang Dahua", .camera },
    .{ "Amcrest", .camera },
    .{ "Arlo Technology", .camera },
    .{ "Ring LLC", .camera },
    .{ "Blink by Amazon", .camera },
    .{ "D&M Holdings", .speaker }, // Denon and Marantz
    .{ "Bose Corporation", .speaker },
    .{ "eero", .router },
    .{ "Synology", .nas },
    .{ "QNAP", .nas },
    .{ "Raspberry Pi", .computer },
    .{ "VMware", .computer },
    .{ "Brother Industries", .printer },
    .{ "Lexmark", .printer },
    .{ "Seiko Epson", .printer },
    .{ "Espressif", .home },
    .{ "Bouffalo Lab", .home }, // Wi-Fi chips, as Espressif
    .{ "Hong Kong Bouffalo Lab", .home },
    .{ "Nest Labs", .home },
    .{ "Chengdu Meross", .home },
    .{ "Lumi United", .home }, // Aqara
    .{ "Lifi Labs", .home }, // LIFX
    .{ "Nanoleaf", .home },
    .{ "Lutron", .home },
    .{ "ecobee", .home },
    .{ "tado", .home },
    .{ "iRobot", .home },
    .{ "Beijing Roborock", .home },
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
