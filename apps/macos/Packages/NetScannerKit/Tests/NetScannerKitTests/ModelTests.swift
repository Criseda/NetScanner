import Foundation
import Testing

@testable import NetScannerKit

@Suite("Host sorting")
struct HostSortingTests {
    let named = DiscoveredHost(ip: IPv4(10, 0, 0, 9), source: .tcp, hostname: "nas")
    let unnamedLow = DiscoveredHost(ip: IPv4(10, 0, 0, 2), source: .arp)
    let unnamedHigh = DiscoveredHost(ip: IPv4(10, 0, 0, 10), source: .tcp)
    let other = DiscoveredHost(ip: IPv4(10, 0, 0, 3), source: .mdns, hostname: "Apple-TV")

    var hosts: [DiscoveredHost] { [unnamedHigh, named, unnamedLow, other] }

    @Test func sortsByIPNumerically() {
        let sorted = hosts.sorted(using: HostComparator(.ip))
        #expect(sorted.map(\.ip.description) == ["10.0.0.2", "10.0.0.3", "10.0.0.9", "10.0.0.10"])
        let reversed = hosts.sorted(using: HostComparator(.ip, order: .reverse))
        #expect(reversed.map(\.ip.description) == ["10.0.0.10", "10.0.0.9", "10.0.0.3", "10.0.0.2"])
    }

    @Test func keepsBlanksLastInBothDirectionsInAddressOrder() {
        let forward = hosts.sorted(using: HostComparator(.name))
        #expect(forward.map(\.ip.description) == ["10.0.0.3", "10.0.0.9", "10.0.0.2", "10.0.0.10"])
        let reverse = hosts.sorted(using: HostComparator(.name, order: .reverse))
        #expect(reverse.map(\.ip.description) == ["10.0.0.9", "10.0.0.3", "10.0.0.2", "10.0.0.10"])
    }

    @Test func sortsUnscannedHostsLast() {
        var scanned = unnamedHigh
        scanned.openPorts = []
        let sorted = [named, scanned].sorted(using: HostComparator(.openPorts, order: .reverse))
        #expect(sorted.first == scanned)
    }
}

@Suite("Names of devices without a hostname")
struct DeviceNameTests {
    /// The same cases as in the Windows app's `DeviceNameTests`.
    @Test(arguments: [
        ("Espressif Inc.", "Espressif device"),
        ("Apple, Inc.", "Apple device"),
        ("Intel Corporate", "Intel device"),
        ("Philips Lighting BV", "Philips Lighting device"),
        ("Sagemcom Broadband SAS", "Sagemcom Broadband device"),
        ("Samsung Electronics Co.,Ltd", "Samsung Electronics device"),
        ("Xiaomi Communications Co Ltd", "Xiaomi Communications device"),
        ("Salcomp (Shenzhen) CO., LTD.", "Salcomp device"),
        ("Nokia Danmark A/S", "Nokia Danmark device"),
        ("LG Electronics", "LG Electronics device"),
        ("Matrix Comsec Private Limited", "Matrix Comsec device"),
        ("Huawei Device Co., Ltd.", "Huawei Device"),
        ("Company", "Company device"),
        ("(unnamed)", "(unnamed) device"),
        ("Private", "Unknown device"),
        (" ", "Unknown device"),
        (nil, "Unknown device"),
    ] as [(String?, String)])
    func namesADeviceAfterItsManufacturer(vendor: String?, name: String) {
        #expect(DeviceName.withoutHostname(vendor: vendor, kindLabel: DeviceKind.unknownLabel) == name)
    }

    @Test func usesTheKindWithoutAManufacturer() {
        // As a phone that hides its MAC address.
        let phone = DiscoveredHost(ip: IPv4(10, 0, 0, 4), source: .mdns, kind: .phone)
        #expect(phone.nameWithoutHostname() == "Phone")
        #expect(!phone.matches("unknown"))

        let thisMac = DiscoveredHost(ip: IPv4(10, 0, 0, 5), source: .tcp)
        #expect(thisMac.nameWithoutHostname(isThisMac: true) == "This Mac")
        #expect(thisMac.nameWithoutHostname() == "Unknown device")
    }

    @Test func findsThisMacByWhatItsRowSays() {
        var host = DiscoveredHost(ip: IPv4(10, 0, 0, 5), source: .tcp)
        #expect(host.matches("this mac", isThisMac: true))
        #expect(!host.matches("unknown", isThisMac: true))
        #expect(!host.matches("this mac"))
        #expect(host.matches("unknown"))

        host.hostname = "studio"
        host.kind = .computer
        #expect(host.matches("this mac", isThisMac: true))
        #expect(host.matches("studio", isThisMac: true))
        #expect(host.matches("computer", isThisMac: true))
    }

    @Test func isFoundButNeverTakenForTheHostname() {
        var lamp = DiscoveredHost(ip: IPv4(10, 0, 0, 6), source: .arp, vendor: "Espressif Inc.")
        #expect(lamp.hostname == nil)
        #expect(lamp.matches("espressif device"))
        #expect(!ResultExport.csv([lamp]).contains("Espressif device"))
        #expect(!ResultExport.tabSeparated([lamp]).contains("Espressif device"))

        lamp.hostname = "lamp"
        #expect(!lamp.matches("espressif device"))
    }

    @Test func sortsAfterEveryHostname() {
        let lamp = DiscoveredHost(ip: IPv4(10, 0, 0, 1), source: .arp, vendor: "Apple, Inc.")
        let named = DiscoveredHost(ip: IPv4(10, 0, 0, 2), source: .tcp, hostname: "zebra")
        for order in [SortOrder.forward, .reverse] {
            #expect([lamp, named].sorted(using: HostComparator(.name, order: order)) == [named, lamp])
        }
    }
}

@Suite("Web pages of a device")
struct WebPageTests {
    let ssh = OpenPort(port: 22, service: "SSH", category: .remote)

    private func device(_ openPorts: [OpenPort], scanned: PortRange) -> DiscoveredHost {
        var host = DiscoveredHost(ip: IPv4(10, 0, 0, 1), source: .tcp)
        host.apply(
            PortRecord(
                ip: host.ip, place: HostPlace(network: nil, macAddress: nil, route: nil), scannedAt: .now,
                openPorts: openPorts, scannedPorts: scanned))
        return host
    }

    @Test func mayBeThereBeforeAPortScan() {
        let host = DiscoveredHost(ip: IPv4(10, 0, 0, 1), source: .tcp)
        #expect(host.webPages.isEmpty)
        #expect(host.possibleWebPage?.absoluteString == "http://10.0.0.1")
        #expect(host.hasBrowserEntry)
    }

    @Test func areTheOpenWebPortsAfterOne() {
        let host = device(
            [
                ssh, OpenPort(port: 443, service: "HTTPS", category: .web),
                OpenPort(port: 8080, service: "HTTP alt", category: .web),
            ], scanned: .all)
        #expect(host.webPages.map(\.absoluteString) == ["https://10.0.0.1:443", "http://10.0.0.1:8080"])
        #expect(host.possibleWebPage == nil)
        #expect(host.hasBrowserEntry)
    }

    /// The same as in the Windows app: only a scan of port 80 can say that
    /// there is no page on it.
    @Test func mayStillBeThereWhenPort80WasNotScanned() {
        #expect(!device([ssh], scanned: .wellKnown).hasBrowserEntry)
        #expect(!device([], scanned: PortRange(80, 80)).hasBrowserEntry)
        #expect(device([ssh], scanned: PortRange(22, 22)).possibleWebPage != nil)
        #expect(device([], scanned: PortRange(81, 1024)).possibleWebPage != nil)

        // A page that is known takes the place of the guess.
        let web = OpenPort(port: 8080, service: "HTTP alt", category: .web)
        #expect(device([web], scanned: PortRange(8080, 8080)).possibleWebPage == nil)

        // A result that does not say what was scanned.
        let unknown = DiscoveredHost(ip: IPv4(10, 0, 0, 1), source: .tcp, openPorts: [ssh])
        #expect(unknown.possibleWebPage != nil)
    }
}

@Suite("Open ports")
struct OpenPortTests {
    @Test func hidesDescriptionsThatRepeatTheName() {
        #expect(OpenPort(port: 80, service: "HTTP", iana: "http", description: "http").distinctDescription == nil)
        #expect(OpenPort(port: 22, service: "SSH", description: "Secure Shell").distinctDescription == "Secure Shell")
    }

    @Test func picksTheWebScheme() {
        #expect(OpenPort(port: 443, category: .web, web: .https).webURL(host: IPv4(10, 0, 0, 1))?.absoluteString == "https://10.0.0.1:443")
        #expect(OpenPort(port: 8080, service: "HTTP alt", category: .web).webScheme == "http")
        #expect(OpenPort(port: 9443, iana: "tungsten-https", category: .web).webScheme == "https")
        #expect(OpenPort(port: 10000, service: "Webmin / NDMP", category: .web, web: .https).webScheme == "https")
    }

    @Test func offersTheOtherSchemeWhereTheUsualOneMayBeWrong() {
        let webmin = OpenPort(port: 10000, category: .web, web: .https)
        #expect(webmin.otherWebScheme == .http)
        #expect(webmin.webURL(host: IPv4(10, 0, 0, 1), scheme: .http)?.absoluteString == "http://10.0.0.1:10000")
        #expect(OpenPort(port: 8123, category: .home, web: .http).otherWebScheme == .https)
        #expect(OpenPort(port: 80, category: .web, web: .http).otherWebScheme == nil)
        #expect(OpenPort(port: 443, category: .web, web: .https).otherWebScheme == nil)
        #expect(OpenPort(port: 22, category: .remote).otherWebScheme == nil)
    }

    @Test func knowsWhichPortsHaveAWebPage() {
        #expect(OpenPort(port: 8123, service: "Home Assistant", category: .home, web: .http).isWeb)
        #expect(OpenPort(port: 8080, category: .web).isWeb)
        #expect(!OpenPort(port: 22, service: "SSH", category: .remote).isWeb)
        #expect(!OpenPort(port: 40000).isWeb)
    }

    @Test func summarizes() {
        let ports = [OpenPort(port: 80, service: "HTTP"), OpenPort(port: 22, service: "SSH"), OpenPort(port: 443), OpenPort(port: 8123)]
        #expect(ports.summary() == "22 SSH, 80 HTTP, 443, +1 more")
        #expect([OpenPort]().summary() == "None open")
    }

    @Test func labelsUnknownCategories() {
        #expect(PortCategory(engineValue: "gaming")?.label == "Gaming")
        #expect(PortCategory(engineValue: nil) == nil)
    }
}

@Suite("Progress")
struct ProgressTests {
    @Test func clampsAndFormats() {
        let progress = ScanProgress(phase: .sweep, done: 127, total: 254)
        #expect(progress.fraction == 0.5)
        #expect(ScanProgress(phase: .identify, done: 12, total: 9).done == 9)
        #expect(ScanProgress(phase: .identify, done: 3, total: 9).countText == "3 of 9")
    }
}

@Suite("Export")
struct ExportTests {
    @Test func quotesCSVFields() {
        let csv = ResultExport.csv(headers: ["A", "B"], rows: [["x,y", "say \"hi\""], ["plain", ""]])
        #expect(csv == "A,B\r\n\"x,y\",\"say \"\"hi\"\"\"\r\nplain,\r\n")
    }

    @Test func keepsDeviceNamesFromRunningAsFormulas() {
        let rows = [["=HYPERLINK(\"x\")", "a=b"], ["+cmd", "-1"], ["@SUM(A1)", ""]]
        #expect(
            ResultExport.csv(headers: ["A", "B"], rows: rows)
                == "A,B\r\n\"'=HYPERLINK(\"\"x\"\")\",a=b\r\n'+cmd,'-1\r\n'@SUM(A1),\r\n")
        #expect(
            ResultExport.tabSeparated(headers: ["A", "B"], rows: rows)
                == "A\tB\n'=HYPERLINK(\"x\")\ta=b\n'+cmd\t'-1\n'@SUM(A1)\t\n")
    }

    /// A spreadsheet takes a leading quote as the start of a quoted cell.
    @Test func keepsQuotesInCopiedNamesFromStartingACell() {
        let rows = [["\"=1+1\"", "\"Bob"], ["say \"hi\"", ""]]
        #expect(
            ResultExport.tabSeparated(headers: ["A", "B"], rows: rows)
                == "A\tB\n'\"=1+1\"\t'\"Bob\nsay \"hi\"\t\n")
        // In a file the quotes are doubled, which already makes them text.
        #expect(
            ResultExport.csv(headers: ["A", "B"], rows: rows)
                == "A,B\r\n\"\"\"=1+1\"\"\",\"\"\"Bob\"\r\n\"say \"\"hi\"\"\",\r\n")
    }

    /// With an accent after it, Swift no longer finds the `=` or the `"` as a character.
    @Test func seesSpecialCharactersUnderAnAccent() {
        let rows = [["=\u{301}1", "\"\u{301}x", "a,\u{301}b"]]
        // By scalar here too: comparing strings is what must not hide a mistake.
        let csv = ResultExport.csv(headers: ["A", "B", "C"], rows: rows)
        #expect(
            Array(csv.unicodeScalars)
                == Array("A,B,C\r\n'=\u{301}1,\"\"\"\u{301}x\",\"a,\u{301}b\"\r\n".unicodeScalars))
        let copied = ResultExport.tabSeparated(headers: ["A", "B", "C"], rows: rows)
        #expect(
            Array(copied.unicodeScalars)
                == Array("A\tB\tC\n'=\u{301}1\t'\"\u{301}x\ta,\u{301}b\n".unicodeScalars))
    }

    @Test func flattensTabsInTSV() {
        #expect(ResultExport.tabSeparated(headers: ["A"], rows: [["a\tb\nc"]]) == "A\na b c\n")
    }

    @Test func copiesEverythingKnownOfAHost() {
        let found = Date(timeIntervalSince1970: 1_790_000_000)
        let time = found.formatted(date: .numeric, time: .standard)
        let hosts = [
            DiscoveredHost(
                ip: IPv4(10, 0, 0, 1), source: .ssdp, foundAt: found, hostname: "gateway",
                macAddress: "00:50:56:a1:b2:c3", vendor: "Example Networks", kind: .router,
                openPorts: [OpenPort(port: 80, service: "HTTP"), OpenPort(port: 4)]),
            DiscoveredHost(ip: IPv4(10, 0, 0, 2), source: .arp, foundAt: found, openPorts: []),
            DiscoveredHost(ip: IPv4(10, 0, 0, 3), source: .tcp, foundAt: found),
        ]
        #expect(
            ResultExport.tabSeparated(hosts) == """
                Name\tIP Address\tManufacturer\tMAC Address\tFound Via\tOpen Ports\tFound At\tKind\tStatus
                gateway\t10.0.0.1\tExample Networks\t00:50:56:a1:b2:c3\tSSDP\t4, 80 HTTP\t\(time)\tRouter\t
                \t10.0.0.2\t\t\tARP\tNone open\t\(time)\t\t
                \t10.0.0.3\t\t\tTCP\t\t\(time)\t\t

                """)
    }

    /// Those not seen come last and are never "new", nor this Mac, whose
    /// address one of them can have had.
    @Test func saysWhatTheScanChangedInCopiedRows() {
        var new = DiscoveredHost(ip: IPv4(10, 0, 0, 1), source: .arp, kind: .phone)
        new.firstSeen = .now
        var away = DiscoveredHost(ip: IPv4(10, 0, 0, 2), source: .arp, kind: .computer)
        away.firstSeen = .now
        let known = DiscoveredHost(ip: IPv4(10, 0, 0, 3), source: .arp, kind: .computer)
        let rows = ResultExport.tabSeparated([new, known], notSeen: [away], ownAddresses: [away.ip])
            .split(separator: "\n")
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).suffix(2).joined(separator: "|") }
        #expect(rows == ["Kind|Status", "Phone|New", "Computer|", "Computer|Not seen in this scan"])
    }

    /// The kind of this Mac is the one on screen in copied rows, and the
    /// engine's in a file, as in the Windows app.
    @Test func copiesThisMacAsThisMac() {
        let mac = DiscoveredHost(ip: IPv4(10, 0, 0, 4), source: .arp, kind: .computer)
        let other = DiscoveredHost(ip: IPv4(10, 0, 0, 5), source: .arp, kind: .computer)
        let kinds = ResultExport.tabSeparated([mac, other], ownAddresses: [mac.ip])
            .split(separator: "\n").dropFirst()
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false)[7] }
        #expect(kinds == ["This Mac", "Computer"])
        #expect(ResultExport.csv([mac]).contains(",computer,"))
    }

    @Test(arguments: [
        "router", "tv", "speaker", "console", "camera", "nas", "computer", "tablet", "phone", "printer", "home",
        "drone",
    ])
    func keepsTheEnginesIdOfAKind(id: String) {
        #expect(DeviceKind(engineValue: id)?.engineValue == id)
    }

    @Test func saysWhyAFileWasNotSavedUnlessCancelled() {
        let file = URL(filePath: "/tmp/hosts.csv")
        #expect(ResultExport.failureReason(.success(file)) == nil)
        #expect(ResultExport.failureReason(.failure(CocoaError(.userCancelled))) == nil)
        #expect(
            ResultExport.failureReason(.failure(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))) == nil)

        let full = CocoaError(.fileWriteOutOfSpace)
        #expect(ResultExport.failureReason(.failure(full)) == full.localizedDescription)
    }
}
