import Foundation
import Testing

@testable import NetScannerKit

/// The example scan the engine's own tests write and both apps read
/// (`protocol/README.md` at the top of the repository).
@Suite("Shared protocol example")
struct ProtocolExampleTests {
    private func events() throws -> [EngineEvent?] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../..").standardized
        let text = try String(contentsOf: root.appending(path: "protocol/discovery.ndjson"), encoding: .utf8)
        return text.split(separator: "\n").map { EngineEventDecoder().decode(Data($0.utf8)) }
    }

    @Test func everyLineIsAnEventThisAppKnows() throws {
        let events = try events()
        #expect(!events.isEmpty)
        #expect(!events.contains(nil))
    }

    @Test func detailsCarryTheKind() throws {
        let kinds = try events().compactMap { event -> DeviceKind?? in
            if case .hostDetail(let detail) = event { .some(detail.kind) } else { nil }
        }
        #expect(kinds == [.router, .nas, nil])
    }
}
