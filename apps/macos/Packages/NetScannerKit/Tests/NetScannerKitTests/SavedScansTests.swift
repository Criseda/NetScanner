import Foundation
import Synchronization
import Testing

@testable import NetScannerKit

/// Every test has a folder of its own: the files of whoever runs them are
/// never touched.
final class TestFolder: Sendable {
    let url = URL.temporaryDirectory.appending(path: "netscanner-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

    deinit { try? FileManager.default.removeItem(at: url) }

    func setReadable(_ isReadable: Bool, file name: String) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: isReadable ? 0o600 : 0o000],
            ofItemAtPath: url.appending(path: name).path(percentEncoded: false))
    }
}

/// A clock that only moves when told to.
final class TestClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_798_800_000))

    var now: Date { time.withLock { $0 } }

    func advance(days: Double) { time.withLock { $0 += days * 24 * 60 * 60 } }
}

@Suite("Saved devices")
struct SavedScansTests {
    private let folder = TestFolder()
    private let clock = TestClock()
    private let home = "192.168.1.0/24 00:11:22:33:44:55"
    private let cafe = "192.168.1.0/24 66:77:88:99:aa:bb"
    private let subnet = Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24)

    /// As a new launch of the app: nothing but the file is left.
    private func launch() -> SavedScans {
        SavedScans(folder: folder.url) { [clock] in clock.now }
    }

    private func nas(_ lastOctet: UInt8 = 10) -> DiscoveredHost {
        DiscoveredHost(
            ip: IPv4(192, 168, 1, lastOctet), source: .tcp, foundAt: Date(timeIntervalSince1970: 1_798_800_000),
            hostname: "nas", macAddress: "00:11:32:11:22:33", vendor: "Synology", kind: .nas)
    }

    @Test func returnsTheDevicesAsTheyWere() {
        let unknown = DiscoveredHost(
            ip: IPv4(192, 168, 1, 25), source: .other("lldp"), foundAt: clock.now, kind: .other("robot"))
        launch().record([unknown, nas()], of: subnet, on: home)
        let saved = launch().scan(of: subnet, on: home)
        #expect(saved?.scannedAt == clock.now)
        #expect(saved?.hosts == [nas(), unknown])
    }

    @Test func belongsToOneNetworkAndRange() {
        launch().record([nas()], of: Subnet(address: IPv4(192, 168, 1, 7), prefixLength: 24), on: home)
        #expect(launch().scan(of: subnet, on: home) != nil)  // The same range, written in another way.
        #expect(launch().scan(of: subnet, on: cafe) == nil)
        #expect(launch().scan(of: subnet, on: nil) == nil)
        #expect(launch().scan(of: Subnet(address: subnet.address, prefixLength: 28), on: home) == nil)
    }

    @Test func savesNothingOnANetworkThatCannotBeRecognised() {
        launch().record([nas()], of: subnet, on: nil)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path(percentEncoded: false)))
    }

    @Test func onlyTheLastScanCounts() {
        launch().record([nas(), nas(11)], of: subnet, on: home)
        launch().record([nas()], of: subnet, on: cafe)
        launch().record([nas(12)], of: subnet, on: home)
        #expect(launch().scan(of: subnet, on: home)?.hosts.map(\.ip) == [nas(12).ip])
        #expect(launch().scan(of: subnet, on: cafe)?.hosts == [nas()])

        launch().record([], of: subnet, on: home)
        #expect(launch().scan(of: subnet, on: home)?.hosts == [])
        #expect(launch().scan(of: subnet, on: cafe)?.hosts == [nas()])
    }

    @Test func nothingFoundAndNothingKnownIsNotSaved() {
        launch().record([], of: subnet, on: home)
        #expect(launch().scan(of: subnet, on: home) == nil)
    }

    /// The cases that both apps follow (`protocol/device-changes.json`).
    @Test func followsTheSharedCasesOfWhatChanged() throws {
        struct Device: Decodable {
            let ip: String
            let mac: String?
        }
        struct Scan: Decodable {
            let range: String
            let ping: Bool
            let found: [Device]
        }
        struct Case: Decodable {
            let `case`: String
            let earlier_scans: [Scan]
            let scan: Scan
            let new: [String]
            let not_seen: [String]
        }

        func record(_ scan: Scan) throws -> ScanChanges? {
            let hosts = try scan.found.map { device in
                DiscoveredHost(
                    ip: try #require(IPv4(device.ip)), source: .tcp, foundAt: clock.now, macAddress: device.mac)
            }
            return launch().record(hosts, of: try Subnet(validating: scan.range), on: home, usedPing: scan.ping)
        }

        let cases = try JSONDecoder().decode([Case].self, from: protocolExample("device-changes.json"))
        #expect(!cases.isEmpty)
        for example in cases {
            #expect(launch().clear())
            for earlier in example.earlier_scans {
                _ = try record(earlier)
                clock.advance(days: 0.1)
            }
            let changes = try #require(try record(example.scan))
            let new = changes.firstSeen.filter { $0.value == clock.now }.keys.sorted().map(\.description)
            #expect(new == example.new, "\(example.case)")
            #expect(changes.notSeen.map(\.ip.description) == example.not_seen, "\(example.case)")
        }
    }

    @Test func aNewDeviceStaysNewAfterTheNextScan() {
        launch().record([nas()], of: subnet, on: home)
        #expect(launch().scan(of: subnet, on: home)?.hosts.map(\.firstSeen) == [nil])
        let phone = DiscoveredHost(ip: IPv4(192, 168, 1, 30), source: .arp, foundAt: clock.now)
        let shownUp = clock.now
        launch().record([nas(), phone], of: subnet, on: home)
        clock.advance(days: 0.5)
        let changes = launch().record([nas(), phone], of: subnet, on: home)
        #expect(changes?.firstSeen == [phone.ip: shownUp])
        #expect(launch().scan(of: subnet, on: home)?.hosts.map(\.firstSeen) == [nil, shownUp])
    }

    // MARK: What a scan can say

    @Test func theFirstScanOfARangeHasNothingToCompareWith() {
        #expect(launch().record([nas()], of: subnet, on: home)?.isCompared == false)
        #expect(launch().scan(of: subnet, on: home)?.isCompared == false)
        #expect(launch().record([nas()], of: subnet, on: cafe)?.isCompared == false)  // Another network.

        #expect(launch().record([nas()], of: subnet, on: home)?.isCompared == true)
        #expect(launch().scan(of: subnet, on: home)?.isCompared == true)
    }

    @Test(arguments: [
        ("192.168.0.0/16", true),
        ("192.168.1.0/25", false),  // Says nothing of the other half.
        ("192.168.2.0/24", false),
    ])
    func anotherRangeOnlyComparesWhenItHadAllOfThisOne(earlier: String, isCompared: Bool) throws {
        launch().record([nas()], of: try Subnet(validating: earlier), on: home)
        #expect(launch().record([nas()], of: subnet, on: home)?.isCompared == isCompared)
    }

    @Test func pingIsNotComparedWithWhatTheUsualMethodFinds() {
        launch().record([nas()], of: subnet, on: home, usedPing: true)
        #expect(launch().record([nas()], of: subnet, on: home)?.isCompared == false)
        #expect(launch().record([nas()], of: subnet, on: home, usedPing: true)?.isCompared == true)
    }

    @Test(arguments: [true, false])
    func keepsWhetherDevicesWereIdentified(identified: Bool) {
        launch().record([nas()], of: subnet, on: home, identified: identified)
        #expect(launch().scan(of: subnet, on: home)?.isIdentified == identified)
    }

    /// As builds before this one wrote it.
    @Test func anOlderFileDoesNotSayWhatWasComparedOrIdentified() throws {
        for _ in 1...2 { launch().record([nas()], of: subnet, on: home, identified: true) }
        let url = folder.url.appending(path: "devices.json")
        let older = try String(contentsOf: url, encoding: .utf8)
            .replacing("\"isCompared\":true,", with: "").replacing("\"isIdentified\":true,", with: "")
        #expect(!older.contains("isCompared") && !older.contains("isIdentified"))
        try Data(older.utf8).write(to: url)

        let saved = try #require(launch().scan(of: subnet, on: home))
        #expect(saved.hosts == [nas()])
        let listed = try #require(ListedScan(saved))
        #expect(!listed.isCompared && !listed.isIdentified)
        #expect(listed.isComplete && listed.endedAt == clock.now)
    }

    @Test func marksANewDeviceForADay() {
        var host = nas()
        #expect(!host.isNew)
        host.firstSeen = .now
        #expect(host.isNew)
        #expect(host.matches("new"))
        host.firstSeen = Date.now - 24 * 60 * 60
        #expect(!host.isNew)
    }

    @Test func keepsDevicesThatWereNotSeenUntilTheyAreOld() {
        let phone = { [clock] in
            DiscoveredHost(ip: IPv4(192, 168, 1, 30), source: .arp, foundAt: clock.now)
        }
        launch().record([nas(), phone()], of: subnet, on: home)
        clock.advance(days: 50)
        #expect(launch().record([phone()], of: subnet, on: home)?.notSeen == [nas()])
        #expect(launch().scan(of: subnet, on: home)?.notSeen == [nas()])
        // 90 days after it was last seen, although the scan is recent.
        clock.advance(days: 41)
        #expect(launch().scan(of: subnet, on: home)?.notSeen == [])
        // With its last device, a range is forgotten: not everything is new.
        clock.advance(days: 50)
        #expect(launch().record([phone()], of: subnet, on: home)?.firstSeen == [:])
    }

    @Test func forgetsOldResultsOnTheDiskToo() throws {
        launch().record([nas()], of: subnet, on: home)
        clock.advance(days: 90)
        #expect(launch().scan(of: subnet, on: home) != nil)
        clock.advance(days: 1)
        launch().forgetOld()
        let text = try String(contentsOf: folder.url.appending(path: "devices.json"), encoding: .utf8)
        #expect(text == "[]")
    }

    @Test func aDamagedFileIsAnEmptyOne() throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.url.appending(path: "devices.json"))
        #expect(launch().scan(of: subnet, on: home) == nil)
        launch().record([nas()], of: subnet, on: home)
        #expect(launch().scan(of: subnet, on: home) != nil)
    }

    @Test func keepsAFileThatCannotBeRead() throws {
        launch().record([nas()], of: subnet, on: home)
        try folder.setReadable(false, file: "devices.json")
        #expect(launch().scan(of: subnet, on: home) == nil)
        #expect(launch().record([nas(11)], of: subnet, on: cafe) == nil)
        try folder.setReadable(true, file: "devices.json")
        #expect(launch().scan(of: subnet, on: home)?.hosts == [nas()])
    }

    @Test func clears() {
        #expect(launch().clear())
        launch().record([nas()], of: subnet, on: home)
        #expect(launch().clear())
        #expect(launch().scan(of: subnet, on: home) == nil)
    }

    // MARK: The list on screen

    private func apply(_ event: EngineEvent, to list: inout DeviceList) -> Bool {
        list.apply(event) { _ in nil }
    }

    private func listWithSavedScan() -> DeviceList {
        launch().record([nas(), nas(11), nas(12)], of: subnet, on: home)
        var list = DeviceList()
        list.show(launch().scan(of: subnet, on: home))
        return list
    }

    @Test func aScanBringsTheSavedListUpToDate() {
        var list = listWithSavedScan()
        #expect(list.hosts.count == 3)

        list.startScan(of: subnet, updating: true)
        #expect(list.hosts.count == 3)
        let (again, unnamed, new) = (nas().ip, nas(11).ip, IPv4(192, 168, 1, 30))
        let firstAnswers = [again, unnamed, new].map { apply(.hostFound($0, .arp), to: &list) }
        #expect(firstAnswers == [true, true, true])
        let secondAnswer = apply(.hostFound(again, .tcp), to: &list)
        #expect(!secondAnswer)
        #expect(list.hosts[again]?.hostname == "nas")
        #expect(list.hosts[again]?.source == .arp)
        let detail = HostDetail(ip: again, hostname: "new-name", macAddress: nil, vendor: nil)
        let isIdentified = apply(.hostDetail(detail), to: &list)
        #expect(isIdentified)
        #expect(list.found.count == 3)
        #expect(list.savedScan != nil)

        list.finishScan(identified: true)
        #expect(Set(list.hosts.keys) == [again, unnamed, new])
        #expect(list.hosts[again]?.hostname == "new-name")
        #expect(list.notSeen.isEmpty)
        // Not identified this time, so it can be another device.
        #expect(list.hosts[unnamed]?.hostname == nil)
        #expect(list.savedScan == nil)
    }

    /// The Mac went to another network during the scan, and came back.
    @Test func aDiscardedScanLeavesTheSavedListAsItWas() {
        var list = listWithSavedScan()
        let before = list.hosts
        list.startScan(of: subnet, updating: true)
        let stranger = IPv4(192, 168, 1, 77)
        let detail = HostDetail(ip: nas().ip, hostname: "cafe-till", macAddress: "66:77:88:99:aa:cc", vendor: nil)
        for event in [EngineEvent.hostFound(stranger, .tcp), .hostFound(nas().ip, .arp), .hostDetail(detail)] {
            _ = apply(event, to: &list)
        }
        #expect(list.hosts != before)
        list.discardScan()
        #expect(list.hosts == before)
        #expect(list.savedScan != nil)
        #expect(list.found.isEmpty)
    }

    /// The phone was not seen by the last scan. The rescan finds it, and is
    /// stopped before it is done.
    @Test func aStoppedScanListsNoDeviceTwice() {
        let (phoneIP, otherIP) = (IPv4(192, 168, 1, 30), IPv4(192, 168, 1, 31))
        let (phoneMAC, otherMAC) = ("02:00:00:00:00:30", "02:00:00:00:00:31")
        func stopped(at ip: IPv4, macAddress: String?) -> DeviceList {
            let phone = DiscoveredHost(ip: phoneIP, source: .arp, foundAt: clock.now, macAddress: phoneMAC)
            _ = launch().clear()
            launch().record([nas(), phone], of: subnet, on: home)
            launch().record([nas()], of: subnet, on: home)
            var list = DeviceList()
            list.show(launch().scan(of: subnet, on: home))
            #expect(list.notSeen.map(\.ip) == [phoneIP])
            list.startScan(of: subnet, updating: true)
            _ = apply(.hostFound(ip, .arp), to: &list)
            if let macAddress {
                let detail = HostDetail(ip: ip, hostname: nil, macAddress: macAddress, vendor: nil)
                _ = apply(.hostDetail(detail), to: &list)
            }
            list.endScanEarly()
            #expect(list.hosts[ip] != nil)
            #expect(list.savedScan != nil)
            return list
        }
        // At its address, not identified yet.
        #expect(stopped(at: phoneIP, macAddress: nil).notSeen.isEmpty)
        // At another address.
        #expect(stopped(at: otherIP, macAddress: phoneMAC).notSeen.isEmpty)
        // Another device has its address, or only another one answered.
        #expect(stopped(at: phoneIP, macAddress: otherMAC).notSeen.map(\.ip) == [phoneIP])
        #expect(stopped(at: otherIP, macAddress: otherMAC).notSeen.map(\.ip) == [phoneIP])
    }

    /// The second scan is stopped before it finds the phone that the first
    /// one found, whose row is still listed.
    @Test func twoStoppedScansListNoDeviceTwice() {
        let (before, now) = (IPv4(192, 168, 1, 30), IPv4(192, 168, 1, 31))
        let mac = "02:00:00:00:00:30"
        let gone = DiscoveredHost(ip: IPv4(192, 168, 1, 40), source: .arp, foundAt: clock.now)
        let phone = DiscoveredHost(ip: before, source: .arp, foundAt: clock.now, macAddress: mac)
        launch().record([nas(), phone, gone], of: subnet, on: home)
        launch().record([nas()], of: subnet, on: home)
        var list = DeviceList()
        list.show(launch().scan(of: subnet, on: home))
        #expect(list.notSeen.map(\.ip) == [before, gone.ip])

        list.startScan(of: subnet, updating: true)
        _ = apply(.hostFound(now, .arp), to: &list)
        _ = apply(.hostDetail(HostDetail(ip: now, hostname: nil, macAddress: mac, vendor: nil)), to: &list)
        list.endScanEarly()
        #expect(list.notSeen.map(\.ip) == [gone.ip])

        list.startScan(of: subnet, updating: true)
        _ = apply(.hostFound(nas().ip, .arp), to: &list)
        list.endScanEarly()
        #expect(list.hosts[now]?.macAddress == mac)
        #expect(list.notSeen.map(\.ip) == [gone.ip])
    }

    /// On another network, the Mac can get the address of a listed printer.
    @Test func marksThisMacByItsAddressesOfThen() {
        let (then, later) = (IPv4(192, 168, 1, 20), IPv4(192, 168, 1, 21))
        var list = DeviceList()
        list.startScan(of: subnet, updating: false, ownAddresses: [then])
        _ = apply(.hostFound(then, .tcp), to: &list)
        list.finishScan(identified: true)
        list.show(launch().record(Array(list.hosts.values), of: subnet, on: home))
        #expect(list.ownAddresses == [then])

        list.show(launch().scan(of: subnet, on: home), ownAddresses: [then])
        list.startScan(of: subnet, updating: true, ownAddresses: [later])
        #expect(list.ownAddresses == [later])
        list.discardScan()
        #expect(list.ownAddresses == [later])
        list.show(nil as SavedScan?)
        #expect(list.ownAddresses.isEmpty)
    }

    @Test func showsTheLastPortScanOfEveryDevice() {
        var list = listWithSavedScan()
        let record = PortRecord(
            ip: nas().ip, place: HostPlace(network: home, macAddress: nil, route: nil), scannedAt: clock.now,
            openPorts: [OpenPort(port: 22)], scannedPorts: .wellKnown)
        let isChanged = list.setKnownPorts { $0.ip == record.ip ? record : nil }
        #expect(isChanged)
        #expect(list.hosts[record.ip]?.openPorts == record.openPorts)
        #expect(list.hosts[record.ip]?.portsScannedAt == clock.now)
        #expect(list.hosts[nas(11).ip]?.openPorts == nil)
        let isChangedAgain = list.setKnownPorts { $0.ip == record.ip ? record : nil }
        #expect(!isChangedAgain)
        _ = list.setKnownPorts { _ in nil }
        #expect(list.hosts[record.ip]?.openPorts == nil)
    }

    @Test func aScanOfAnotherNetworkStartsEmpty() {
        var list = listWithSavedScan()
        list.startScan(of: subnet, updating: false)
        #expect(list.hosts.isEmpty)
        #expect(list.savedScan == nil)
    }

    @Test func marksAndListsWhatChanged() {
        launch().record([nas(), nas(11)], of: subnet, on: home)
        var list = DeviceList()
        list.startScan(of: subnet, updating: false)
        let phone = IPv4(192, 168, 1, 30)
        _ = apply(.hostFound(nas().ip, .tcp), to: &list)
        _ = apply(.hostFound(phone, .tcp), to: &list)
        list.finishScan(identified: true)
        list.show(launch().record(Array(list.hosts.values), of: subnet, on: home))
        #expect(list.hosts[phone]?.firstSeen == clock.now)
        #expect(list.hosts[nas().ip]?.firstSeen == nil)
        #expect(list.notSeen.map(\.ip) == [nas(11).ip])

        // After a launch, one that is back leaves the list once identified.
        list.show(launch().scan(of: subnet, on: home))
        #expect(list.notSeen.map(\.ip) == [nas(11).ip])
        list.startScan(of: subnet, updating: true)
        _ = apply(.hostFound(nas(11).ip, .tcp), to: &list)
        #expect(list.notSeen.count == 1)
        let detail = HostDetail(ip: nas(11).ip, hostname: nil, macAddress: nas().macAddress, vendor: nil)
        _ = apply(.hostDetail(detail), to: &list)
        #expect(list.notSeen.isEmpty)
    }
}
