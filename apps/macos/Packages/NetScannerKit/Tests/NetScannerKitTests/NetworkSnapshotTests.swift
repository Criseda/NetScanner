import Darwin
import Foundation
import Testing

@testable import NetScannerKit

@Suite("Recognising a network")
struct NetworkSnapshotTests {
    private let router = IPv4(192, 168, 1, 1)
    private let mac = IPv4(192, 168, 1, 20)
    private let home = "192.168.1.0/24 00:11:22:33:44:55"

    /// The cases that both apps follow (`protocol/networks.json`).
    @Test func followsTheSharedCases() throws {
        struct Place: Decodable {
            let subnet: String
            let router_mac: String?

            var id: String? {
                get throws { HostPlace.networkID(subnet: try Subnet(validating: subnet), routerMAC: router_mac) }
            }
        }
        struct Case: Decodable {
            let `case`: String
            let scanned_on: Place
            let now_on: Place
            let same_network: Bool
        }

        let cases = try JSONDecoder().decode([Case].self, from: protocolExample("networks.json"))
        #expect(!cases.isEmpty)
        for example in cases {
            let (then, now) = (try example.scanned_on.id, try example.now_on.id)
            #expect((then != nil && then == now) == example.same_network, "\(example.case)")
        }
    }

    @Test func placesHostsOnTheirNetwork() {
        let snapshot = makeSnapshot()
        let nas = IPv4(192, 168, 1, 10)
        #expect(
            snapshot.place(of: nas)
                == HostPlace(
                    network: home, macAddress: "00:11:32:11:22:33",
                    route: HostRoute(interfaceIndex: 4, router: nil, source: mac)))
        // Behind the router: its network, and no MAC address.
        #expect(
            snapshot.place(of: IPv4(203, 0, 113, 7))
                == HostPlace(
                    network: home, macAddress: nil,
                    route: HostRoute(interfaceIndex: 4, router: router, source: mac)))
        #expect(snapshot.place(of: mac).network == home)
        #expect(snapshot.place(of: Subnet(address: nas, prefixLength: 24)).network == home)
    }

    /// For the summary of the network.
    @Test func saysHowTheMacIsConnectedToARange() {
        let wifi = NetworkConnection(name: "Wi-Fi", address: mac, router: router)
        let snapshot = makeSnapshot()
        let range = Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24)
        #expect(snapshot.connection(to: range) == wifi)
        #expect(snapshot.connection(to: Subnet(address: IPv4(192, 168, 1, 128), prefixLength: 25)) == wifi)
        // Larger than the network, and reached over it.
        #expect(snapshot.connection(to: Subnet(address: IPv4(192, 168, 0, 0), prefixLength: 16)) == wifi)
        // Behind the router.
        #expect(snapshot.connection(to: Subnet(address: IPv4(10, 9, 0, 0), prefixLength: 24)) == nil)
        // The router is known without its MAC address, and not without a route.
        #expect(makeSnapshot(neighbors: []).connection(to: range) == wifi)
        #expect(makeSnapshot(routes: [lan]).connection(to: range)?.router == nil)
        #expect(makeSnapshot(routes: [lan]).connection(to: range)?.address == mac)
    }

    /// A VPN took over a part of the network that the Mac is on.
    @Test func aRangeBehindATunnelIsNotOnTheNetworkAroundIt() {
        func route(to destination: Subnet, over index: Int) -> RouteEntry {
            RouteEntry(destination: destination, router: nil, interfaceIndex: index, isScoped: false)
        }
        let part = Subnet(address: IPv4(192, 168, 1, 128), prefixLength: 25)
        // No network to scan is on that interface, so its name is not known.
        let tunnel = makeSnapshot(routes: [lan, defaultRoute, route(to: part, over: 9)])
        #expect(tunnel.connection(to: part) == nil)
        #expect(tunnel.connection(to: Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24))?.address == mac)

        // The Mac reaches itself over the loopback interface.
        let first = Subnet(address: IPv4(192, 168, 1, 129), prefixLength: 32)
        let own = makeSnapshot(routes: [lan, defaultRoute, route(to: first, over: 1)])
        #expect(own.connection(to: part)?.address == mac)
    }

    @Test func doesNotRecogniseWhatItCannotRead() {
        // No MAC address of the router, no default route, no routes at all.
        #expect(makeSnapshot(neighbors: []).place(of: router).network == nil)
        #expect(makeSnapshot(routes: [lan]).place(of: router).network == nil)
        #expect(makeSnapshot(routes: []).place(of: router) == HostPlace(network: nil, macAddress: nil, route: nil))
        // Two devices with the router's address, on two interfaces.
        let both = [
            NeighborEntry(ip: router, macAddress: "00:11:22:33:44:55"),
            NeighborEntry(ip: router, macAddress: "66:77:88:99:aa:bb"),
        ]
        #expect(makeSnapshot(neighbors: both).place(of: router).network == nil)
    }

    @Test func aTunnelIsNotRecognised() {
        // A VPN that takes all traffic, as two halves of everything. The
        // network it runs over stays recognised.
        let tunnel = [
            RouteEntry(destination: Subnet(address: IPv4(0, 0, 0, 0), prefixLength: 1), router: nil, interfaceIndex: 9, isScoped: false),
            RouteEntry(destination: Subnet(address: IPv4(128, 0, 0, 0), prefixLength: 1), router: nil, interfaceIndex: 9, isScoped: false),
        ]
        let snapshot = makeSnapshot(routes: [lan, defaultRoute] + tunnel)
        #expect(
            snapshot.place(of: IPv4(203, 0, 113, 7))
                == HostPlace(
                    network: nil, macAddress: nil,
                    route: HostRoute(interfaceIndex: 9, router: nil, source: nil)))
        #expect(snapshot.place(of: router).network == home)
    }

    @Test func aScopedDefaultRouteNamesTheRouterOnly() {
        let scoped = RouteEntry(
            destination: Subnet(address: IPv4(0, 0, 0, 0), prefixLength: 0), router: router, interfaceIndex: 4, isScoped: true)
        let snapshot = makeSnapshot(routes: [lan, scoped])
        #expect(snapshot.place(of: router).network == home)
        #expect(snapshot.place(of: IPv4(203, 0, 113, 7)).route == nil)
    }

    @Test func comparesPlaces() {
        let way = HostRoute(interfaceIndex: 4, router: nil, source: mac)
        let other = HostRoute(interfaceIndex: 5, router: nil, source: mac)
        let known = HostPlace(network: home, macAddress: nil, route: way)
        let unknown = HostPlace(network: nil, macAddress: nil, route: way)
        #expect(known.isSameNetwork(as: HostPlace(network: home, macAddress: nil, route: other)))
        #expect(known.isSameNetwork(as: unknown))
        #expect(!unknown.isSameNetwork(as: HostPlace(network: nil, macAddress: nil, route: other)))
        #expect(!unknown.isSameNetwork(as: HostPlace(network: nil, macAddress: nil, route: nil)))
        #expect(!HostPlace.areDifferent(nil, "00:11:22:33:44:55"))
        #expect(!HostPlace.areDifferent("AA:bb:cc:dd:ee:ff", "aa:bb:cc:dd:ee:ff"))
        #expect(HostPlace.areDifferent("00:11:22:33:44:55", "66:77:88:99:aa:bb"))
    }

    /// Decides whether a saved list stays on screen.
    @Test func aSavedScanStaysWhileTheMacIsOnItsNetwork() {
        func scan(of subnet: String, on network: String) -> SavedScan {
            SavedScan(network: network, subnet: subnet, scannedAt: .now, isPingOnly: false, devices: [])
        }
        let saved = scan(of: "192.168.1.0/24", on: home)
        #expect(saved.isStillHere(on: makeSnapshot()))
        #expect(!scan(of: "192.168.1.0/24", on: "192.168.1.0/24 66:77:88:99:aa:bb").isStillHere(on: makeSnapshot()))

        // The router's MAC address is not known at the moment.
        let unsure = makeSnapshot(neighbors: [])
        #expect(!unsure.isRecognised)
        #expect(saved.isStillHere(on: unsure))
        #expect(!scan(of: "192.168.2.0/24", on: "192.168.2.0/24 00:11:22:33:44:55").isStillHere(on: unsure))

        let offline = NetworkSnapshot(networks: [], interfaceIndexes: [:], routes: [], neighbors: [])
        #expect(!saved.isStillHere(on: offline))
        #expect(offline.isRecognised)
        #expect(makeSnapshot().isRecognised)
    }

    @MainActor @Test func noticesThatTheMacMoved() {
        let way = HostRoute(interfaceIndex: 4, router: nil, source: mac)
        var place = HostPlace(network: home, macAddress: nil, route: way)

        let stayed = PlaceWatch { place }
        place.network = nil  // The MAC address is no longer known: no change.
        #expect(stayed.stayed()?.network == home)
        place.network = "192.168.1.0/24 66:77:88:99:aa:bb"
        #expect(stayed.stayed() == nil)

        // The scan was the first to reach the router.
        place = HostPlace(network: nil, macAddress: nil, route: way)
        let recognised = PlaceWatch { place }
        place.network = home
        #expect(recognised.stayed()?.network == home)
        #expect(recognised.start.isSameNetwork(as: place))

        place = HostPlace(network: nil, macAddress: nil, route: way)
        let returned = PlaceWatch { place }
        place.route = nil
        returned.check()
        place.route = way
        #expect(returned.stayed() == nil)
    }

    @Test func readsThisMacsNetworks() {
        // The content depends on the Mac; reading it must not crash.
        let snapshot = NetworkSnapshot.read()
        for network in snapshot.networks { _ = snapshot.place(of: network.address) }
    }

    @Test func readsRoutesFromADump() {
        var dump = Data()
        // default, 192.168.1.0/24 with a shortened mask, a neighbor, a host.
        dump += message(flags: RTF_UP | RTF_GATEWAY, destination: [0, 0, 0, 0], gateway: inet([192, 168, 1, 1]), mask: [])
        dump += message(
            flags: RTF_UP | RTF_IFSCOPE, destination: [192, 168, 1, 0], gateway: link, mask: [7, 0, 0, 0, 255, 255, 255, 0])
        dump += message(flags: RTF_UP | RTF_HOST | RTF_LLINFO, destination: [192, 168, 1, 9], gateway: link, mask: nil)
        dump += message(flags: RTF_UP | RTF_HOST, destination: [127, 0, 0, 1], gateway: link, mask: nil)
        let routes = dump.withUnsafeBytes { RouteTable.routes(inDump: $0) }
        #expect(
            routes == [
                RouteEntry(destination: Subnet(address: IPv4(0, 0, 0, 0), prefixLength: 0), router: router, interfaceIndex: 4, isScoped: false),
                RouteEntry(destination: Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24), router: nil, interfaceIndex: 4, isScoped: true),
                RouteEntry(destination: Subnet(address: IPv4(127, 0, 0, 1), prefixLength: 32), router: nil, interfaceIndex: 4, isScoped: false),
            ])
        #expect(dump.dropLast(4).withUnsafeBytes { RouteTable.routes(inDump: $0) }.count == 2)
    }

    // MARK: - Helpers

    private var lan: RouteEntry {
        RouteEntry(destination: Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24), router: nil, interfaceIndex: 4, isScoped: false)
    }

    private var defaultRoute: RouteEntry {
        RouteEntry(destination: Subnet(address: IPv4(0, 0, 0, 0), prefixLength: 0), router: router, interfaceIndex: 4, isScoped: false)
    }

    private func makeSnapshot(routes: [RouteEntry]? = nil, neighbors: [NeighborEntry]? = nil) -> NetworkSnapshot {
        NetworkSnapshot(
            networks: [
                LocalNetwork(
                    subnet: Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24), address: mac,
                    interfaceName: "en0", displayName: "Wi-Fi", isPrimary: true)
            ],
            interfaceIndexes: ["en0": 4],
            routes: routes ?? [lan, defaultRoute],
            neighbors: neighbors ?? [
                NeighborEntry(ip: router, macAddress: "00:11:22:33:44:55"),
                NeighborEntry(ip: IPv4(192, 168, 1, 10), macAddress: "00:11:32:11:22:33"),
            ])
    }

    private func inet(_ octets: [UInt8]) -> [UInt8] {
        [16, UInt8(AF_INET), 0, 0] + octets + [UInt8](repeating: 0, count: 8)
    }

    /// A `sockaddr_dl` without a name or address.
    private var link: [UInt8] { [20, UInt8(AF_LINK)] + [UInt8](repeating: 0, count: 18) }

    /// One route message: header, destination, gateway, mask. An empty
    /// mask takes 4 bytes, as in the kernel; nil leaves it out.
    private func message(flags: Int32, destination: [UInt8], gateway: [UInt8], mask: [UInt8]?) -> Data {
        var body = inet(destination) + gateway
        var addresses = RTA_DST | RTA_GATEWAY
        if let mask {
            addresses |= RTA_NETMASK
            body += mask.isEmpty ? [0, 0, 0, 0] : mask
        }
        var header = rt_msghdr()
        header.rtm_msglen = UInt16(MemoryLayout<rt_msghdr>.size + body.count)
        header.rtm_flags = flags
        header.rtm_addrs = addresses
        header.rtm_index = 4
        return withUnsafeBytes(of: header) { Data($0) } + body
    }
}

/// A file of `protocol/`, at the top of the repository.
func protocolExample(_ name: String) throws -> Data {
    let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../..").standardized
    return try Data(contentsOf: root.appending(path: "protocol/\(name)"))
}
