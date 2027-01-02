import Foundation
import Testing

@testable import NetScannerKit

@Suite("Port scan of a device")
struct DevicePortScanTests {
    private let nas = DiscoveredHost(
        ip: IPv4(10, 0, 0, 9), source: .tcp, hostname: "nas", macAddress: "00:11:32:aa:bb:cc")

    @Test func showsPortsInOrderAsTheyAreFound() {
        var scan = DevicePortScan(of: nas)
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
        var scan = DevicePortScan(of: nas)
        scan.apply([.portFound(OpenPort(port: 22, service: "SSH"))])
        scan.apply([.portScanFinished(openPorts: [22, 80], elapsed: .seconds(1))])
        #expect(scan.isComplete)
        // The name that was streamed stays, and the missed port is added.
        #expect(scan.ports == [OpenPort(port: 22, service: "SSH"), OpenPort(port: 80)])
    }

    @Test func belongsToTheSameDeviceAfterAnotherDiscovery() {
        let scan = DevicePortScan(of: nas)
        #expect(scan.isOf(DiscoveredHost(ip: nas.ip, source: .arp)))
        #expect(scan.isOf(DiscoveredHost(ip: nas.ip, source: .arp, macAddress: "00:11:32:AA:BB:CC")))
    }

    @Test func belongsToNoOtherDevice() {
        let scan = DevicePortScan(of: nas)
        #expect(!scan.isOf(DiscoveredHost(ip: IPv4(10, 0, 0, 8), source: .tcp)))
        // The address went to another device.
        #expect(!scan.isOf(DiscoveredHost(ip: nas.ip, source: .tcp, macAddress: "00:11:32:aa:bb:cd")))
    }
}
