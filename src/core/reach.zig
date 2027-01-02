//! Whether an address is on a network this computer is connected to.
//!
//! A scan cannot tell a host that drops every probe from one that is not
//! there, and waits for both. But a private address only means something
//! on its own network. Without a connection to that network, its probes go
//! the way of everything else, to a router that does not know the address,
//! and a scan of all ports waits half a minute to find nothing (a laptop
//! that left the Wi-Fi the host is on, say).
//!
//! It is no proof: that router may know the way, as in an office with many
//! networks. So it only explains a silence. It never ends a scan.

const bindings = @import("bindings");

/// Whether `ip` is a private address that this computer knows no way to
/// but the one to everywhere. Each network it is connected to has a route
/// of its own, and so has what a VPN or a second router leads to. Asks the
/// system only, and needs no privileges. False when the system does not say.
pub fn isOffNetwork(ip: [4]u8) bool {
    return isPrivate(ip) and (bindings.takesDefaultRoute(ip) orelse false);
}

/// The addresses many networks use at once: RFC 1918, and the link-local
/// ones (RFC 3927). 100.64.0.0/10 is left out: it is the provider's or a
/// VPN's, and routed.
pub fn isPrivate(ip: [4]u8) bool {
    return switch (ip[0]) {
        10 => true,
        172 => ip[1] >= 16 and ip[1] < 32,
        192 => ip[1] == 168,
        169 => ip[1] == 254,
        else => false,
    };
}
