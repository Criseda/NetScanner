import Darwin

/// One IPv4 route of the kernel's routing table.
struct RouteEntry: Hashable, Sendable {
    /// The network it leads to, 0.0.0.0/0 for a default route.
    let destination: Subnet
    /// The router's address; nil when the network is attached directly.
    let router: IPv4?
    let interfaceIndex: Int
    /// Only for traffic that is bound to its interface. Every interface
    /// but the primary one has such a default route, and it is the only
    /// way to learn that interface's router.
    let isScoped: Bool
}

/// The kernel's routing table. Reading it needs no rights, and nothing is
/// sent.
enum RouteTable {
    /// The IPv4 routes, or none when the table cannot be read: then no
    /// network is recognised, which only means that nothing is saved.
    static func read() -> [RouteEntry] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0]
        // The table can grow between sizing and reading.
        for _ in 0..<3 {
            var needed = 0
            guard sysctl(&mib, UInt32(mib.count), nil, &needed, nil, 0) == 0 else { return [] }
            var length = needed + needed / 2 + MemoryLayout<rt_msghdr>.size
            var buffer = [UInt8](repeating: 0, count: length)
            let status = buffer.withUnsafeMutableBytes { bytes in
                sysctl(&mib, UInt32(mib.count), bytes.baseAddress, &length, nil, 0)
            }
            if status == 0 {
                return buffer.withUnsafeBytes { routes(inDump: UnsafeRawBufferPointer(rebasing: $0[..<length])) }
            }
            if errno != ENOMEM { return [] }
        }
        return []
    }

    /// Walks a `sysctl(NET_RT_DUMP)` dump. Separate from ``read()`` so it
    /// can be tested on a buffer built by hand. Malformed or truncated
    /// messages end the walk instead of reading past the buffer.
    static func routes(inDump dump: UnsafeRawBufferPointer) -> [RouteEntry] {
        var routes: [RouteEntry] = []
        var offset = 0
        while offset + MemoryLayout<rt_msghdr>.size <= dump.count {
            let header = dump.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self)
            let length = Int(header.rtm_msglen)
            guard length >= MemoryLayout<rt_msghdr>.size, offset + length <= dump.count else { break }
            let message = UnsafeRawBufferPointer(rebasing: dump[offset..<offset + length])
            offset += length
            if let route = route(header: header, message: message) { routes.append(route) }
        }
        return routes
    }

    private static func route(header: rt_msghdr, message: UnsafeRawBufferPointer) -> RouteEntry? {
        // Each neighbor has an entry of its own, which says nothing that
        // the route of its subnet does not.
        guard header.rtm_flags & (RTF_LLINFO | RTF_BLACKHOLE) == 0 else { return nil }

        // The destination, the router and the mask follow the header in
        // this order, each only if its bit is set.
        var offset = MemoryLayout<rt_msghdr>.size
        var addresses: [Int32: UnsafeRawBufferPointer] = [:]
        for bit in [RTA_DST, RTA_GATEWAY, RTA_NETMASK] where header.rtm_addrs & bit != 0 {
            guard offset < message.count else { return nil }
            let length = Int(message[offset])
            guard offset + length <= message.count else { return nil }
            addresses[bit] = UnsafeRawBufferPointer(rebasing: message[offset..<offset + length])
            // Padded to 4 bytes; an empty one still takes 4.
            offset += length > 0 ? (length + 3) & ~3 : 4
        }

        guard let destination = addresses[RTA_DST], family(of: destination) == AF_INET else { return nil }
        let prefixLength: Int
        if header.rtm_flags & RTF_HOST != 0 {
            prefixLength = 32
        } else {
            // The mask's zeros at the end are cut off. That of a default
            // route is empty. Its family is not set.
            let mask = addresses[RTA_NETMASK].map(ipv4)?.rawValue ?? 0
            prefixLength = mask.nonzeroBitCount
            guard (~mask).leadingZeroBitCount == prefixLength else { return nil }
        }

        var router: IPv4?
        if header.rtm_flags & RTF_GATEWAY != 0 {
            guard let gateway = addresses[RTA_GATEWAY], family(of: gateway) == AF_INET else { return nil }
            router = ipv4(gateway)
        }
        return RouteEntry(
            destination: Subnet(address: ipv4(destination), prefixLength: prefixLength),
            router: router,
            interfaceIndex: Int(header.rtm_index),
            isScoped: header.rtm_flags & RTF_IFSCOPE != 0)
    }

    private static func family(of address: UnsafeRawBufferPointer) -> Int32? {
        address.count >= 2 ? Int32(address[1]) : nil
    }

    /// The address in a `sockaddr_in`, at byte 4. Missing bytes are zero.
    private static func ipv4(_ address: UnsafeRawBufferPointer) -> IPv4 {
        let octets = (4..<8).map { $0 < address.count ? address[$0] : 0 }
        return IPv4(octets[0], octets[1], octets[2], octets[3])
    }
}
