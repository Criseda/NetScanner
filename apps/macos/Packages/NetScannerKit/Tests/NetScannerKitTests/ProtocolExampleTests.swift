import Foundation
import Testing

@testable import NetScannerKit

/// The example output the engine's own tests write and both apps read
/// (`protocol/README.md` at the top of the repository).
@Suite("Shared protocol examples")
struct ProtocolExampleTests {
    private func lines(of name: String) throws -> [Data] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../..").standardized
        let text = try String(contentsOf: root.appending(path: "protocol/\(name).ndjson"), encoding: .utf8)
        return text.split(separator: "\n").map { Data($0.utf8) }
    }

    private func events(in name: String) throws -> [EngineEvent?] {
        try lines(of: name).map { EngineEventDecoder().decode($0) }
    }

    @Test func readsADiscoveryScan() throws {
        let router = IPv4(192, 168, 1, 1)
        let nas = IPv4(192, 168, 1, 10)
        let quiet = IPv4(192, 168, 1, 25)
        #expect(
            try events(in: "discovery") == [
                .subnetStarted(first: IPv4(192, 168, 1, 0), last: IPv4(192, 168, 1, 255)),
                .progress(ScanProgress(phase: .sweep, done: 120, total: 254)),
                .hostFound(router, .ssdp),
                .hostFound(nas, .tcp),
                .hostFound(quiet, .arp),
                .progress(ScanProgress(phase: .identify, done: 3, total: 3)),
                .hostDetail(
                    HostDetail(
                        ip: router, hostname: "gateway", macAddress: "00:50:56:a1:b2:c3",
                        vendor: "Example Networks", kind: .router)),
                .hostDetail(
                    HostDetail(
                        ip: nas, hostname: "nas-storage", macAddress: "00:11:32:11:22:33",
                        vendor: "Synology Incorporated", kind: .nas)),
                .hostDetail(HostDetail(ip: quiet, hostname: nil, macAddress: nil, vendor: nil)),
                .subnetFinished(hostCount: 3, elapsed: .milliseconds(1843)),
            ])
    }

    @Test func readsAPortScan() throws {
        #expect(
            try events(in: "ports") == [
                .portFound(
                    OpenPort(
                        port: 22, service: "SSH", iana: "ssh",
                        description: "The Secure Shell (SSH) Protocol", category: .remote)),
                .progress(ScanProgress(phase: .ports, done: 512, total: 1024)),
                .portFound(OpenPort(port: 4, service: nil, iana: nil, description: nil, category: nil)),
                .portFound(
                    OpenPort(
                        port: 443, service: "HTTPS", iana: "https",
                        description: "http protocol over TLS/SSL", category: .web, web: .https)),
                .progress(ScanProgress(phase: .ports, done: 1024, total: 1024)),
                .portScanFinished(openPorts: [4, 22, 443], elapsed: .milliseconds(512)),
            ])
    }

    @Test func readsAnError() throws {
        #expect(
            try events(in: "error") == [
                .failure(message: "Invalid subnet '192.168.1.0/33' (use CIDR like 192.168.1.0/24)")
            ])
    }

    @Test func answersARequestForTheNeighborTable() throws {
        let lines = try lines(of: "neighbors")
        #expect(EngineEventDecoder().decode(lines[0]) == .neighborsRequest(id: 1))

        let entry = NeighborEntry(ip: IPv4(192, 168, 1, 1), macAddress: "00:50:56:a1:b2:c3")
        let reply = NeighborsReply(id: 1, table: .success([entry])).line
        // As objects: the engine does not care about the order of keys.
        let sent = try #require(try JSONSerialization.jsonObject(with: reply) as? NSDictionary)
        let expected = try #require(try JSONSerialization.jsonObject(with: lines[1]) as? NSDictionary)
        #expect(sent == expected)
    }
}
