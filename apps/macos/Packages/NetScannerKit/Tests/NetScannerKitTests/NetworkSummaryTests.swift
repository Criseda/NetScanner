import Foundation
import Testing

@testable import NetScannerKit

/// The same cases as `NetworkSummaryTests.cs` of the Windows app.
@Suite("Network summary")
struct NetworkSummaryTests {
    private static let home = Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24)
    private static let away = Subnet(address: IPv4(10, 9, 0, 0), prefixLength: 24)
    private static let scannedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private static let counts = NetworkSummary.DeviceCounts(all: 5, new: 2, unidentified: 1)
    private static let wifi = NetworkConnection(
        name: "Wi-Fi", address: IPv4(192, 168, 1, 20), router: IPv4(192, 168, 1, 1))

    /// A summary of `home`, unless the scan or the subnet says otherwise.
    private func summarize(
        subnet: Subnet? = Self.home, scan: ListedScan?, devices: NetworkSummary.DeviceCounts = Self.counts,
        hasLeft: Bool = false, on connection: NetworkConnection? = nil
    ) -> NetworkSummary? {
        NetworkSummary(subnet: subnet, scan: scan, devices: devices, hasLeft: hasLeft) { _ in connection }
    }

    private func finished(isCompared: Bool = true, isIdentified: Bool = true) -> ListedScan {
        ListedScan(of: Self.home, savedAt: Self.scannedAt, isCompared: isCompared, isIdentified: isIdentified)
    }

    private func ended(isComplete: Bool = true, isCompared: Bool = false, identifies: Bool = true) -> ListedScan {
        var scan = ListedScan(of: Self.home)
        scan.end(at: Self.scannedAt, isComplete: isComplete, identifies: identifies)
        scan.isCompared = isCompared
        return scan
    }

    private func expectFigures(
        _ summary: NetworkSummary?, devices: Int?, new: Int?, unidentified: Int?, lastScan: Date?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let summary = try #require(summary, sourceLocation: sourceLocation)
        #expect(summary.devices == devices, sourceLocation: sourceLocation)
        #expect(summary.new == new, sourceLocation: sourceLocation)
        #expect(summary.unidentified == unidentified, sourceLocation: sourceLocation)
        #expect(summary.lastScan == lastScan, sourceLocation: sourceLocation)
    }

    private func expectConnection(
        _ summary: NetworkSummary?, _ connection: NetworkConnection?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let summary = try #require(summary, sourceLocation: sourceLocation)
        #expect(summary.network == connection?.name, sourceLocation: sourceLocation)
        #expect(summary.thisMac == connection?.address, sourceLocation: sourceLocation)
        #expect(summary.router == connection?.router, sourceLocation: sourceLocation)
    }

    // MARK: Figures

    @Test func aFinishedScanHasEveryFigureAndFact() throws {
        let summary = summarize(scan: finished(), on: Self.wifi)
        try expectFigures(summary, devices: 5, new: 2, unidentified: 1, lastScan: Self.scannedAt)
        try expectConnection(summary, Self.wifi)
        #expect(summary?.range == Self.home)
    }

    @Test func beforeAScanThereAreOnlyFacts() throws {
        let summary = summarize(scan: nil, devices: .none, on: Self.wifi)
        try expectFigures(summary, devices: nil, new: nil, unidentified: nil, lastScan: nil)
        try expectConnection(summary, Self.wifi)
    }

    @Test func aRunningScanOnlyCountsDevices() throws {
        try expectFigures(
            summarize(scan: ListedScan(of: Self.home)), devices: 5, new: nil, unidentified: nil, lastScan: nil)
    }

    @Test func aStoppedScanDoesNotSayWhatIsNewOrUnidentified() throws {
        try expectFigures(
            summarize(scan: ended(isComplete: false)), devices: 5, new: nil, unidentified: nil,
            lastScan: Self.scannedAt)
    }

    @Test func nothingFoundOnlyCountsWhenTheScanFinished() throws {
        #expect(summarize(scan: finished(), devices: .none)?.devices == 0)
        try expectFigures(
            summarize(scan: ended(isComplete: false), devices: .none), devices: nil, new: nil,
            unidentified: nil, lastScan: nil)
    }

    @Test func unidentifiedIsOnlyKnownWhenTheScanIdentifiedItsDevices() {
        #expect(summarize(scan: ended())?.unidentified == 1)
        #expect(summarize(scan: ended(identifies: false))?.unidentified == nil)
        #expect(summarize(scan: ended(isComplete: false))?.unidentified == nil)
    }

    @Test func newIsOnlyKnownWhenTheScanWasCompared() throws {
        try expectFigures(
            summarize(scan: finished(isCompared: false)), devices: 5, new: nil, unidentified: 1,
            lastScan: Self.scannedAt)
        #expect(summarize(scan: ended(isCompared: true))?.new == 2)
    }

    @Test func whileASavedListIsScannedAgainOnlyItsDevicesAndAgeAreKnown() throws {
        var scan = finished()
        scan.startUpdate()
        try expectFigures(
            summarize(scan: scan), devices: 5, new: nil, unidentified: nil, lastScan: Self.scannedAt)
    }

    // MARK: Range

    @Test func withoutASubnetThereIsNoSummary() {
        #expect(summarize(subnet: nil, scan: nil) == nil)
    }

    @Test func theSubnetIsWrittenAsARange() {
        let typed = Subnet(address: IPv4(192, 168, 1, 20), prefixLength: 24)
        #expect(summarize(subnet: typed, scan: nil)?.range.description == "192.168.1.0/24")
    }

    @Test func theListedScanGoesBeforeTheSubnetThatIsTyped() {
        #expect(summarize(subnet: Self.away, scan: finished())?.range == Self.home)
    }

    @Test func afterAScanThatEndedEarlyWithoutADeviceTheNextSubnetCounts() {
        func range(after scan: ListedScan) -> Subnet? {
            summarize(subnet: Self.away, scan: scan, devices: .none)?.range
        }
        #expect(range(after: ended(isComplete: false)) == Self.away)
        #expect(range(after: ended()) == Self.home)
        #expect(range(after: ListedScan(of: Self.home)) == Self.home)
    }

    // MARK: Connection

    @Test func aRangeThisMacIsNotOnHasNoConnection() throws {
        try expectConnection(summarize(subnet: Self.away, scan: nil, devices: .none), nil)
    }

    @Test func aScanOfANetworkThatWasLeftKeepsItsFiguresOnly() throws {
        let summary = summarize(scan: finished(), hasLeft: true, on: Self.wifi)
        #expect(summary?.devices == 5)
        try expectConnection(summary, nil)
        // Without a list, the connection of the subnet counts as ever.
        try expectConnection(summarize(scan: nil, devices: .none, hasLeft: true, on: Self.wifi), Self.wifi)
    }
}

/// What the list on screen lets the summary say, from one scan to the next.
@Suite("Figures of the listed scan")
struct ListedFiguresTests {
    private let folder = TestFolder()
    private let clock = TestClock()
    private let home = "192.168.1.0/24 00:11:22:33:44:55"
    private let subnet = Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24)
    private let nas = IPv4(192, 168, 1, 10)
    private let phone = IPv4(192, 168, 1, 30)

    private var saved: SavedScans {
        SavedScans(folder: folder.url) { [clock] in clock.now }
    }

    private func found(_ addresses: IPv4..., in list: inout DeviceList) {
        for ip in addresses {
            _ = list.apply(.hostFound(ip, .tcp)) { _ in nil }
            guard ip == nas else { continue }
            let detail = HostDetail(ip: ip, hostname: "nas", macAddress: nil, vendor: nil, kind: .nas)
            _ = list.apply(.hostDetail(detail)) { _ in nil }
        }
    }

    /// Ends the scan as `DiscoveryModel` does for a complete one.
    private func finish(_ list: inout DeviceList, identified: Bool = true) {
        list.finishScan(identified: identified, at: clock.now)
        list.show(
            saved.record(Array(list.hosts.values), of: subnet, on: home, identified: identified))
    }

    /// The list of a new launch, after two scans: the second found a phone
    /// that nothing is known of.
    private func savedList() -> DeviceList {
        var list = DeviceList()
        list.startScan(of: subnet, updating: false)
        found(nas, in: &list)
        finish(&list)
        list.startScan(of: subnet, updating: false)
        found(nas, phone, in: &list)
        finish(&list)
        var next = DeviceList()
        next.show(saved.scan(of: subnet, on: home))
        return next
    }

    private func expect(
        _ list: DeviceList, devices: Int?, new: Int?, unidentified: Int?, lastScan: Date?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let summary = NetworkSummary(
            subnet: subnet, scan: list.listedScan, devices: list.counts, connection: { _ in nil })
        #expect(summary?.devices == devices, sourceLocation: sourceLocation)
        #expect(summary?.new == new, sourceLocation: sourceLocation)
        #expect(summary?.unidentified == unidentified, sourceLocation: sourceLocation)
        #expect(summary?.lastScan == lastScan, sourceLocation: sourceLocation)
    }

    @Test func theFirstScanOfANetworkDoesNotSayWhatIsNew() {
        var list = DeviceList()
        expect(list, devices: nil, new: nil, unidentified: nil, lastScan: nil)
        list.startScan(of: subnet, updating: false)
        found(nas, phone, in: &list)
        expect(list, devices: 2, new: nil, unidentified: nil, lastScan: nil)
        finish(&list)
        expect(list, devices: 2, new: nil, unidentified: 1, lastScan: clock.now)
    }

    @Test func aSecondScanSaysWhatIsNew() {
        var list = DeviceList()
        list.startScan(of: subnet, updating: false)
        found(nas, in: &list)
        finish(&list)
        clock.advance(days: 0.1)
        list.startScan(of: subnet, updating: false)
        found(nas, in: &list)
        finish(&list)
        // Nothing is new, which is known now.
        expect(list, devices: 1, new: 0, unidentified: 0, lastScan: clock.now)
    }

    @Test func aScanThatIdentifiedNothingDoesNotSayWhatIsUnidentified() {
        var list = DeviceList()
        list.startScan(of: subnet, updating: false)
        found(phone, in: &list)
        finish(&list, identified: false)
        expect(list, devices: 1, new: nil, unidentified: nil, lastScan: clock.now)
        list.show(saved.scan(of: subnet, on: home))
        expect(list, devices: 1, new: nil, unidentified: nil, lastScan: clock.now)
    }

    @Test func aStoppedScanOnlyCountsItsDevices() {
        var list = DeviceList()
        list.startScan(of: subnet, updating: false)
        found(phone, in: &list)
        list.endScanEarly(at: clock.now)
        expect(list, devices: 1, new: nil, unidentified: nil, lastScan: clock.now)
    }

    @Test func aStoppedRescanKeepsTheAgeOfTheSavedListOnly() {
        var list = savedList()
        let savedAt = clock.now
        #expect(list.listedScan?.isCompared == true)
        #expect(list.listedScan?.isIdentified == true)

        clock.advance(days: 1)
        list.startScan(of: subnet, updating: true)
        found(IPv4(192, 168, 1, 40), in: &list)
        expect(list, devices: 3, new: nil, unidentified: nil, lastScan: savedAt)
        list.endScanEarly(at: clock.now)
        expect(list, devices: 3, new: nil, unidentified: nil, lastScan: savedAt)
    }

    @Test func aRescanThatFinishesHasEveryFigureAgain() {
        var list = savedList()
        clock.advance(days: 1)
        list.startScan(of: subnet, updating: true)
        found(nas, phone, in: &list)
        finish(&list)
        #expect(list.listedScan?.isCompared == true)
        #expect(list.listedScan?.isIdentified == true)
        #expect(list.listedScan?.endedAt == clock.now)
    }

    /// The Mac changed networks during it.
    @Test func aDiscardedRescanLeavesTheFiguresAsTheyWere() {
        var list = savedList()
        let before = list.listedScan
        list.startScan(of: subnet, updating: true)
        found(IPv4(192, 168, 1, 77), in: &list)
        list.discardScan()
        #expect(list.listedScan == before)
        #expect(list.hosts.count == 2)
    }

    @Test func clearingTheHistoryTakesTheFigureOfNewDevicesAway() {
        var list = DeviceList()
        for _ in 1...2 {
            list.startScan(of: subnet, updating: false)
            found(nas, phone, in: &list)
            finish(&list)
        }
        #expect(list.listedScan?.isCompared == true)
        list.show(nil as ScanChanges?)
        expect(list, devices: 2, new: nil, unidentified: 1, lastScan: clock.now)
    }

    @Test func clearingTheHistoryTakesASavedListAway() {
        var list = savedList()
        list.show(nil as SavedScan?)
        expect(list, devices: nil, new: nil, unidentified: nil, lastScan: nil)
    }

    /// What is left is the new scan, and the saved time goes too.
    @Test func clearingTheHistoryDuringARescanLeavesTheNewScan() {
        var list = savedList()
        list.startScan(of: subnet, updating: true)
        found(nas, in: &list)
        list.forgetSavedScan()
        #expect(list.savedScan == nil)
        expect(list, devices: 1, new: nil, unidentified: nil, lastScan: nil)

        var stopped = list
        stopped.endScanEarly(at: clock.now)
        expect(stopped, devices: 1, new: nil, unidentified: nil, lastScan: clock.now)

        list.finishScan(identified: true, at: clock.now)
        expect(list, devices: 1, new: nil, unidentified: 0, lastScan: clock.now)
    }

    @Test func countsWhatNothingIsKnownOf() {
        func host(_ last: UInt8, _ vendor: String? = nil, name: String? = nil, kind: DeviceKind? = nil) -> DiscoveredHost {
            DiscoveredHost(ip: IPv4(192, 168, 1, last), source: .arp, hostname: name, vendor: vendor, kind: kind)
        }
        #expect(host(1).isUnidentified())
        // The manufacturer is not disclosed, which says nothing either.
        #expect(host(2, "Private").isUnidentified())
        #expect(host(3, " ").isUnidentified())
        #expect(!host(4, "Espressif Inc.").isUnidentified())
        #expect(!host(5, name: "nas").isUnidentified())
        #expect(!host(6, kind: .phone).isUnidentified())
        // Everybody knows what this Mac is.
        #expect(!host(1).isUnidentified(isThisMac: true))

        var list = DeviceList()
        list.startScan(of: subnet, updating: false)
        found(nas, phone, IPv4(192, 168, 1, 20), in: &list)
        #expect(list.counts.unidentified == 2)
        list.startScan(of: subnet, updating: false, ownAddresses: [IPv4(192, 168, 1, 20)])
        found(nas, phone, IPv4(192, 168, 1, 20), in: &list)
        #expect(list.counts == .init(all: 3, new: 0, unidentified: 1))
    }
}

@Suite("Network of a range")
struct NetworkOfRangeTests {
    private static let wifi = network("192.168.1.0/24", at: IPv4(192, 168, 1, 20), on: "en0", "Wi-Fi", isPrimary: true)
    private static let cable = network("192.168.1.0/24", at: IPv4(192, 168, 1, 21), on: "en5", "Ethernet")
    private static let virtual = network("172.21.224.0/20", at: IPv4(172, 21, 224, 1), on: "bridge100", "bridge100")

    private static func network(
        _ subnet: String, at address: IPv4, on interface: String, _ name: String, isPrimary: Bool = false
    ) -> LocalNetwork {
        LocalNetwork(
            subnet: try! Subnet(validating: subnet), address: address, interfaceName: interface,
            displayName: name, isPrimary: isPrimary)
    }

    private static let ranges: [(String, IPv4?)] = [
        ("192.168.1.0/24", IPv4(192, 168, 1, 20)),
        ("192.168.1.128/25", IPv4(192, 168, 1, 20)),  // a part of it
        ("192.168.0.0/16", nil),  // more than it, and not known to be reached over it
        ("172.21.224.0/20", IPv4(172, 21, 224, 1)),
        ("192.168.2.0/24", nil),
    ]

    @Test(arguments: ranges)
    func isTheOneItIsInsideOf(range: String, address: IPv4?) throws {
        let range = try Subnet(validating: range)
        #expect([Self.virtual, Self.wifi].network(of: range, via: nil)?.address == address)
    }

    @Test func isTheOneItIsReachedOverWhenTheRangeIsLarger() throws {
        let range = try Subnet(validating: "192.168.0.0/16")
        #expect([Self.virtual, Self.wifi].network(of: range, via: "en0") == Self.wifi)
    }

    @Test func isNotAVirtualOneInsideARangeBehindTheRouter() throws {
        let range = try Subnet(validating: "172.21.0.0/16")
        #expect([Self.virtual, Self.wifi].network(of: range, via: "en0") == nil)
    }

    @Test(arguments: ["192.168.1.0/24", "192.168.1.128/25"])
    func isNotTheOneAroundARangeThatIsReachedOverAnother(range: String) throws {
        let range = try Subnet(validating: range)
        #expect([Self.virtual, Self.wifi].network(of: range, via: "bridge100") == nil)
    }

    @Test func isTheOneInUseWhenThereAreTwo() {
        let networks = [Self.wifi, Self.cable]
        #expect(networks.network(of: Self.wifi.subnet, via: "en5") == Self.cable)
        #expect(networks.network(of: Self.wifi.subnet, via: "en0") == Self.wifi)
        // Not known: the first is the one macOS prefers.
        #expect(networks.network(of: Self.wifi.subnet, via: nil) == Self.wifi)
    }
}

@Suite("Age in words")
struct AgeTextTests {
    private static let ages: [(TimeInterval, String)] = [
        (-3_600, "Just now"),  // the clock was set back
        (59, "Just now"),
        (60, "1 minute ago"),
        (5 * 60 + 59, "5 minutes ago"),
        (2 * 3_600, "2 hours ago"),
        (24 * 3_600, "1 day ago"),
        (90 * 24 * 3_600, "90 days ago"),
    ]

    @Test(arguments: ages)
    func isInWholeUnits(seconds: TimeInterval, expected: String) {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        #expect(
            now.addingTimeInterval(-seconds).ageText(now: now, locale: Locale(identifier: "en_US")) == expected)
    }
}
