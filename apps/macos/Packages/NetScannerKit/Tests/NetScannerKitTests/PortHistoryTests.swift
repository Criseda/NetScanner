import Foundation
import Testing

@testable import NetScannerKit

@Suite("Saved port results")
struct PortHistoryTests {
    private let folder = TestFolder()
    private let clock = TestClock()
    private let nas = IPv4(192, 168, 1, 10)
    private let nasMAC = "00:11:32:11:22:33"
    private let ports = [
        OpenPort(port: 22, service: "SSH", iana: "ssh", description: "Secure Shell", category: .remote),
        OpenPort(port: 5000, service: "Synology", category: .other("storage")),
        OpenPort(port: 10000, service: "Webmin", category: .web, web: .https),
    ]
    private let way = HostRoute(interfaceIndex: 4, router: nil, source: IPv4(192, 168, 1, 20))
    private let otherWay = HostRoute(interfaceIndex: 5, router: nil, source: IPv4(192, 168, 1, 21))

    private var home: HostPlace {
        HostPlace(network: "192.168.1.0/24 00:11:22:33:44:55", macAddress: nasMAC, route: way)
    }

    private var cafe: HostPlace {
        HostPlace(network: "192.168.1.0/24 66:77:88:99:aa:bb", macAddress: nil, route: way)
    }

    private var unrecognised: HostPlace { HostPlace(network: nil, macAddress: nil, route: way) }

    private func result(_ openPorts: [OpenPort]) -> PortScanResult {
        PortScanResult(openPorts: openPorts, scannedPorts: .wellKnown)
    }

    /// As a new launch of the app: nothing but the file is left.
    private func launch() -> PortHistory {
        PortHistory(folder: folder.url) { [clock] in clock.now }
    }

    @Test func returnsTheResultAfterALaunch() {
        var history = launch()
        history.record(result(ports.reversed()), of: nas, at: home)
        #expect(history.record(of: nas, at: home)?.openPorts == ports)
        let record = launch().record(of: nas, at: home)
        #expect(record?.openPorts == ports)
        #expect(record?.scannedAt == clock.now)
        #expect(record?.scannedPorts == .wellKnown)
        #expect(launch().record(of: IPv4(192, 168, 1, 11), at: home) == nil)
    }

    /// A file without `web`, or with one that this version does not know.
    @Test func readsAResultThatDoesNotSayHowToOpenAPort() throws {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        let file = folder.url.appending(path: "ports.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        let others = [
            text.replacing(#","web":"https""#, with: ""),
            text.replacing(#""web":"https""#, with: #""web":"gopher""#),
        ]
        for other in others {
            #expect(other != text)
            try other.write(to: file, atomically: true, encoding: .utf8)
            let webmin = launch().record(of: nas, at: home)?.openPorts.last
            #expect(webmin?.port == 10000)
            #expect(webmin?.web == nil)
            #expect(webmin?.isWeb == true)
        }
    }

    @Test func belongsToItsNetwork() {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        #expect(history.record(of: nas, at: cafe) == nil)
        #expect(history.record(of: nas, at: unrecognised) == nil)

        // Each network keeps its own.
        history.record(result([]), of: nas, at: cafe)
        #expect(launch().record(of: nas, at: cafe)?.openPorts == [])
        #expect(launch().record(of: nas, at: home)?.openPorts == ports)
    }

    @Test func belongsToItsDevice() {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        var place = home
        place.macAddress = "00:11:22:33:44:99"
        #expect(history.record(of: nas, at: place) == nil)
        place.macAddress = nasMAC.uppercased()
        #expect(history.record(of: nas, at: place) != nil)
        // An unknown one, now or then, proves nothing.
        place.macAddress = nil
        #expect(history.record(of: nas, at: place) != nil)
        history.record(result(ports), of: nas, at: place)
        #expect(history.record(of: nas, at: home) != nil)
    }

    @Test func anUnrecognisedNetworkIsNotSaved() {
        var history = launch()
        history.record(result(ports), of: nas, at: unrecognised)
        #expect(history.record(of: nas, at: unrecognised) != nil)
        #expect(history.record(of: nas, at: home) != nil)  // Recognised after all.
        #expect(history.record(of: nas, at: HostPlace(network: nil, macAddress: nil, route: otherWay)) == nil)
        #expect(history.record(of: nas, at: HostPlace(network: nil, macAddress: nil, route: nil)) == nil)
        #expect(launch().record(of: nas, at: unrecognised) == nil)

        history.forgetUnrecognised { _ in unrecognised }
        #expect(history.record(of: nas, at: unrecognised) != nil)
        history.forgetUnrecognised { _ in HostPlace(network: nil, macAddress: nil, route: otherWay) }
        #expect(history.record(of: nas, at: unrecognised) == nil)
    }

    @Test func forgetsOldResultsOnTheDiskToo() throws {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        clock.advance(days: 90)
        #expect(launch().record(of: nas, at: home) != nil)
        clock.advance(days: 1)
        #expect(history.record(of: nas, at: home) == nil)
        _ = launch()
        let text = try String(contentsOf: folder.url.appending(path: "ports.json"), encoding: .utf8)
        #expect(text == "[]")
    }

    @Test func readsAResultThatDoesNotSayItsRange() throws {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        let url = folder.url.appending(path: "ports.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        let older = text.replacing(#","scannedPorts":"1-1024""#, with: "")
        #expect(older != text)
        try Data(older.utf8).write(to: url)
        let record = launch().record(of: nas, at: home)
        #expect(record?.openPorts == ports)
        #expect(record?.scannedPorts == nil)
    }

    /// What nobody could read must not be replaced by what is new.
    @Test func keepsAFileThatCannotBeRead() throws {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        history.record(result(ports), of: IPv4(192, 168, 1, 11), at: home)
        try folder.setReadable(false, file: "ports.json")

        var unread = launch()
        #expect(unread.record(of: nas, at: home) == nil)
        unread.record(result([]), of: nas, at: home)
        #expect(unread.record(of: nas, at: home)?.openPorts == [])
        try folder.setReadable(true, file: "ports.json")
        #expect(launch().record(of: nas, at: home)?.openPorts == ports)

        // Once it can be read again, both are kept, the newer one of each.
        unread.record(result(ports), of: IPv4(192, 168, 1, 12), at: home)
        #expect(launch().record(of: nas, at: home)?.openPorts == [])
        #expect(launch().record(of: IPv4(192, 168, 1, 11), at: home)?.openPorts == ports)
        #expect(launch().record(of: IPv4(192, 168, 1, 12), at: home)?.openPorts == ports)
    }

    @Test func clearsAFileThatCannotBeRead() throws {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        try folder.setReadable(false, file: "ports.json")
        var unread = launch()
        let isGone = unread.clear()
        #expect(isGone)
        unread.record(result([]), of: nas, at: home)
        #expect(launch().record(of: nas, at: home)?.openPorts == [])
    }

    @Test func saysWhatWasScannedAndWhen() {
        var host = DiscoveredHost(ip: nas, source: .tcp)
        #expect(host.portScanNote() == nil)

        var history = launch()
        history.record(result([]), of: nas, at: home)
        host.apply(history.record(of: nas, at: home))
        #expect(host.openPorts == [])
        #expect(host.scannedPorts == .wellKnown)
        let weeksLater = clock.now + 30 * 24 * 60 * 60
        let note = host.portScanNote(now: weeksLater) ?? ""
        #expect(note.contains("1-1024"))
        #expect(note.contains(clock.now.formatted(date: .abbreviated, time: .shortened)))

        host.apply(nil as PortRecord?)
        #expect(host.openPorts == nil)
        #expect(host.portScanNote() == nil)
    }

    @Test func namesTheDayUnlessItIsToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let noon = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 12)))
        let morning = noon - 3 * 60 * 60
        #expect(morning.momentText(now: noon, calendar: calendar) == morning.formatted(date: .omitted, time: .standard))
        let yesterday = noon - 24 * 60 * 60
        #expect(
            yesterday.momentText(now: noon, calendar: calendar)
                == yesterday.formatted(date: .abbreviated, time: .shortened))
    }

    @Test func clears() {
        var history = launch()
        history.record(result(ports), of: nas, at: home)
        let isGone = history.clear()
        #expect(isGone)
        #expect(history.record(of: nas, at: home) == nil)
        #expect(launch().record(of: nas, at: home) == nil)
    }
}
