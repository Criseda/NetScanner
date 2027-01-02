import Darwin
import Foundation
import Network

/// The networks this Mac is on at one moment, to tell which network an
/// address belongs to. The subnet alone does not say: a great many
/// networks are 192.168.1.0/24. Together with the MAC address of the
/// router it does.
///
/// Only reads what macOS already knows. Nothing is sent, and no special
/// rights are needed. What cannot be read makes a network "not
/// recognised", never another one.
public struct NetworkSnapshot: Sendable {
    /// The attached networks worth scanning, primary interface first.
    public let networks: [LocalNetwork]

    private let interfaceIndexes: [String: Int]
    private let loopbackIndex: Int
    private let routes: [RouteEntry]
    private let macAddresses: [IPv4: Set<String>]

    init(
        networks: [LocalNetwork], interfaceIndexes: [String: Int], loopbackIndex: Int = 1,
        routes: [RouteEntry], neighbors: [NeighborEntry]
    ) {
        self.networks = networks
        self.interfaceIndexes = interfaceIndexes
        self.loopbackIndex = loopbackIndex
        self.routes = routes
        macAddresses = Dictionary(grouping: neighbors, by: \.ip).mapValues { Set($0.map(\.macAddress)) }
    }

    public static func read() -> NetworkSnapshot {
        let networks = LocalNetworks.current()
        return NetworkSnapshot(
            networks: networks,
            interfaceIndexes: Dictionary(
                networks.map { ($0.interfaceName, Int(if_nametoindex($0.interfaceName))) },
                uniquingKeysWith: { first, _ in first }),
            loopbackIndex: Int(if_nametoindex("lo0")),
            routes: RouteTable.read(),
            neighbors: (try? NeighborTable.read()) ?? [])
    }

    /// This Mac's own address on each network.
    public var ownAddresses: Set<IPv4> { Set(networks.map(\.address)) }

    /// Whether the likeliest network can be told from others with the same
    /// subnet. Also true without any.
    public var isRecognised: Bool {
        networks.first.map { networkID(of: $0) != nil } ?? true
    }

    /// Where `ip` is, seen from this Mac. A host behind the router counts
    /// to the router's network, which decides who has that address.
    public func place(of ip: IPv4) -> HostPlace {
        if let own = networks.first(where: { $0.address == ip }) {
            let index = interfaceIndexes[own.interfaceName] ?? 0
            return HostPlace(
                network: networkID(of: own), macAddress: nil,
                route: HostRoute(interfaceIndex: index, router: nil, source: ip))
        }

        // The most specific route decides, as in the kernel.
        guard
            let route = routes.lazy.filter({ !$0.isScoped && $0.destination.contains(ip) })
                .max(by: { $0.destination.prefixLength < $1.destination.prefixLength })
        else { return HostPlace(network: nil, macAddress: nil, route: nil) }

        let neighbor = route.router ?? ip
        let via = networks.first {
            interfaceIndexes[$0.interfaceName] == route.interfaceIndex && $0.subnet.contains(neighbor)
        }
        let way = HostRoute(
            interfaceIndex: route.interfaceIndex, router: route.router, source: via?.address)
        // No such network: a VPN tunnel, for one.
        guard let via else { return HostPlace(network: nil, macAddress: nil, route: way) }
        return HostPlace(
            network: networkID(of: via),
            macAddress: route.router == nil ? macAddress(of: ip) : nil,
            route: way)
    }

    /// Where the hosts of `subnet` are, by its first one.
    public func place(of subnet: Subnet) -> HostPlace {
        let first = subnet.networkAddress
        return place(of: subnet.prefixLength >= 31 ? first : IPv4(rawValue: first.rawValue + 1))
    }

    /// How this Mac is connected to `range`; nil when it is not on it.
    public func connection(to range: Subnet) -> NetworkConnection? {
        var interface: String?
        // To an address of its own, the Mac goes over the loopback
        // interface, which does not say what the range is on.
        if let index = place(of: range).route?.interfaceIndex, index != loopbackIndex {
            interface = interfaceIndexes.first { $0.value == index }?.key
            // One without a network to scan, such as a VPN tunnel.
            if interface == nil { return nil }
        }
        return networks.network(of: range, via: interface).map {
            NetworkConnection(name: $0.displayName, address: $0.address, router: router(of: $0))
        }
    }

    private func networkID(of network: LocalNetwork) -> String? {
        HostPlace.networkID(
            subnet: network.subnet, routerMAC: router(of: network).flatMap { macAddress(of: $0) })
    }

    private func router(of network: LocalNetwork) -> IPv4? {
        let index = interfaceIndexes[network.interfaceName]
        return routes.lazy.compactMap { route -> IPv4? in
            guard route.destination.prefixLength == 0, route.interfaceIndex == index,
                let router = route.router, network.subnet.contains(router)
            else { return nil }
            return router
        }.first
    }

    /// Nil as well when the table has several, as it can with one address
    /// on two interfaces: which one counts is not known.
    private func macAddress(of ip: IPv4) -> String? {
        guard let known = macAddresses[ip], known.count == 1, let mac = known.first,
            mac != "00:00:00:00:00:00"
        else { return nil }
        return mac
    }

    /// An event whenever this Mac joins or leaves a network, and one at
    /// the start. Joining raises several, the first before the default
    /// route is there.
    public static func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { _ in continuation.yield() }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: .global(qos: .utility))
        }
    }
}

/// Where a host is, as far as known.
public struct HostPlace: Hashable, Sendable {
    /// The network, as "192.168.1.0/24 00:11:22:33:44:55". Nil when it
    /// cannot be recognised: it has no router, the router's MAC address is
    /// not known, or the way there is a VPN tunnel.
    public var network: String?
    /// The host's own MAC address, on a network this Mac is on.
    public var macAddress: String?
    /// The way there; nil without one.
    public var route: HostRoute?

    public init(network: String?, macAddress: String?, route: HostRoute?) {
        self.network = network
        self.macAddress = macAddress
        self.route = route
    }

    /// What a network is recognised by. The Windows app has the same rule,
    /// and `protocol/networks.json` has examples for both.
    public static func networkID(subnet: Subnet, routerMAC: String?) -> String? {
        guard let routerMAC, !routerMAC.isEmpty else { return nil }
        return "\(subnet.networkAddress)/\(subnet.prefixLength) \(routerMAC.lowercased())"
    }

    /// Whether both are on the same network, as far as known: one that
    /// cannot be recognised is taken for the same while the way there is.
    public func isSameNetwork(as other: HostPlace) -> Bool {
        if let network, let otherNetwork = other.network { return network == otherNetwork }
        return route != nil && route == other.route
    }

    /// Whether two MAC addresses are of different devices. An unknown one
    /// proves nothing.
    public static func areDifferent(_ one: String?, _ other: String?) -> Bool {
        guard let one, let other, !one.isEmpty, !other.isEmpty else { return false }
        return one.caseInsensitiveCompare(other) != .orderedSame
    }
}

/// How this Mac reaches a host: through which interface and router (nil
/// when directly), and with which address of its own. As long as it stays
/// the same, the Mac is still on the same network.
public struct HostRoute: Hashable, Sendable {
    public let interfaceIndex: Int
    public let router: IPv4?
    public let source: IPv4?

    public init(interfaceIndex: Int, router: IPv4?, source: IPv4?) {
        self.interfaceIndex = interfaceIndex
        self.router = router
        self.source = source
    }
}

/// Where a host is while it is scanned, to keep the result with its
/// network. Notices when the way there changes, even if it changes back:
/// results that arrived meanwhile could be from either network.
@MainActor
public final class PlaceWatch {
    private let read: () -> HostPlace
    public let start: HostPlace
    private var hasMoved = false
    private var monitoring: Task<Void, Never>?

    public convenience init(_ ip: IPv4) {
        self.init { NetworkSnapshot.read().place(of: ip) }
        follow()
    }

    public convenience init(_ subnet: Subnet) {
        self.init { NetworkSnapshot.read().place(of: subnet) }
        follow()
    }

    /// Without following the changes of this Mac's networks, for tests.
    init(read: @escaping () -> HostPlace) {
        self.read = read
        start = read()
    }

    deinit { monitoring?.cancel() }

    private func follow() {
        monitoring = Task { [weak self] in
            for await _ in NetworkSnapshot.changes() { self?.check() }
        }
    }

    func check() {
        if read().route != start.route { hasMoved = true }
    }

    /// The place, or nil when the Mac changed networks meanwhile. The
    /// router's MAC address may be known only before or only after the
    /// scan; that is no change.
    public func stayed() -> HostPlace? {
        var place = read()
        place.network = place.network ?? start.network
        guard !hasMoved, place.route == start.route,
            start.network == nil || start.network == place.network
        else { return nil }
        return place
    }
}
