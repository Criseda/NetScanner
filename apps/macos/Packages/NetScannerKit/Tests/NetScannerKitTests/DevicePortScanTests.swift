import Foundation
import Testing

@testable import NetScannerKit

@Suite("Port scan of a device")
struct DevicePortScanTests {
    private let nas = DiscoveredHost(
        ip: IPv4(10, 0, 0, 9), source: .tcp, hostname: "nas", macAddress: "00:11:32:aa:bb:cc")
    private let home = HostPlace(
        network: "10.0.0.0/24 00:11:22:33:44:55", macAddress: nil,
        route: HostRoute(interfaceIndex: 4, router: nil, source: IPv4(10, 0, 0, 20)))

    @Test func showsPortsInOrderAsTheyAreFound() {
        var scan = DevicePortScan(of: nas, at: home)
        scan.apply([.portFound(OpenPort(port: 443, service: "HTTPS"))])
        scan.apply([
            .portFound(OpenPort(port: 22, service: "SSH")),
            .progress(ScanProgress(phase: .ports, done: 512, total: 1024)),
        ])
        #expect(scan.ports.map(\.port) == [22, 443])
        #expect(scan.progress?.fraction == 0.5)
        #expect(!scan.isComplete)
    }

    @Test func isCompleteOnlyWithTheSummary() {
        var scan = DevicePortScan(of: nas, at: home)
        scan.apply([.portFound(OpenPort(port: 22, service: "SSH"))])
        scan.apply([.portScanFinished(openPorts: [22, 80], elapsed: .seconds(1))])
        #expect(scan.isComplete)
        // The name that was streamed stays, and the missed port is added.
        #expect(scan.ports == [OpenPort(port: 22, service: "SSH"), OpenPort(port: 80)])
    }

    @Test func hasNoResultFromOutOfReach() {
        var scan = DevicePortScan(of: nas, at: home)
        scan.apply([.offNetwork(nas.ip), .portScanFinished(openPorts: [], elapsed: .seconds(1))])
        #expect(scan.isComplete)
        #expect(!scan.hasResult)
    }

    @Test func hasAResultOnceTheDeviceAnswers() {
        var scan = DevicePortScan(of: nas, at: home)
        scan.apply([.offNetwork(nas.ip)])
        scan.apply([.answered(nas.ip), .portScanFinished(openPorts: [], elapsed: .seconds(1))])
        #expect(!scan.isOffNetwork)
        #expect(scan.hasResult)
    }

    @Test func belongsToTheSameDeviceAfterAnotherDiscovery() {
        let scan = DevicePortScan(of: nas, at: home)
        #expect(scan.isOf(DiscoveredHost(ip: nas.ip, source: .arp)))
        #expect(scan.isOf(DiscoveredHost(ip: nas.ip, source: .arp, macAddress: "00:11:32:AA:BB:CC")))
    }

    @Test func belongsToNoOtherDevice() {
        let scan = DevicePortScan(of: nas, at: home)
        #expect(!scan.isOf(DiscoveredHost(ip: IPv4(10, 0, 0, 8), source: .tcp)))
        // The address went to another device.
        #expect(!scan.isOf(DiscoveredHost(ip: nas.ip, source: .tcp, macAddress: "00:11:32:aa:bb:cd")))
    }

    /// The list changed between the click and the scan.
    @Test func aListedDeviceIsTheSameOnItsNetworkOnly() {
        let listed = ListedDevice(nas, at: home)
        let sameAddress = DiscoveredHost(ip: nas.ip, source: .arp)
        var notRecognised = home
        notRecognised.network = nil
        #expect(listed.isSame(as: ListedDevice(sameAddress, at: home)))
        #expect(listed.isSame(as: ListedDevice(sameAddress, at: notRecognised)))

        let cafe = HostPlace(network: "10.0.0.0/24 66:77:88:99:aa:bb", macAddress: nil, route: home.route)
        #expect(!listed.isSame(as: ListedDevice(sameAddress, at: cafe)))
        #expect(!listed.isSame(as: ListedDevice(sameAddress, at: nil)))
        let printer = DiscoveredHost(ip: nas.ip, source: .arp, macAddress: "00:11:32:aa:bb:cd")
        #expect(!listed.isSame(as: ListedDevice(printer, at: home)))
        #expect(!listed.isSame(as: ListedDevice(DiscoveredHost(ip: IPv4(10, 0, 0, 8), source: .arp), at: home)))
    }

    /// The Mac went to another network, with the same addresses.
    @Test func isNotReachedFromAnotherNetwork() {
        func networks(router: String?, index: Int = 4) -> NetworkSnapshot {
            let lan = Subnet(address: IPv4(10, 0, 0, 0), prefixLength: 24)
            let gateway = IPv4(10, 0, 0, 1)
            return NetworkSnapshot(
                networks: [
                    LocalNetwork(
                        subnet: lan, address: IPv4(10, 0, 0, 20), interfaceName: "en0", displayName: "Wi-Fi",
                        isPrimary: true)
                ],
                interfaceIndexes: ["en0": index],
                routes: [
                    RouteEntry(destination: lan, router: nil, interfaceIndex: index, isScoped: false),
                    RouteEntry(
                        destination: Subnet(address: IPv4(0, 0, 0, 0), prefixLength: 0), router: gateway,
                        interfaceIndex: index, isScoped: false),
                ],
                neighbors: router.map { [NeighborEntry(ip: gateway, macAddress: $0)] } ?? [])
        }
        let scan = DevicePortScan(of: nas, at: home)
        #expect(scan.isReached(on: networks(router: "00:11:22:33:44:55")))
        // The same network over another interface, and one whose router is
        // not known at the moment.
        #expect(scan.isReached(on: networks(router: "00:11:22:33:44:55", index: 7)))
        #expect(scan.isReached(on: networks(router: nil)))
        #expect(!scan.isReached(on: networks(router: "66:77:88:99:aa:bb")))
        #expect(!scan.isReached(on: networks(router: nil, index: 7)))
        #expect(!scan.isReached(on: NetworkSnapshot(networks: [], interfaceIndexes: [:], routes: [], neighbors: [])))
    }
}
