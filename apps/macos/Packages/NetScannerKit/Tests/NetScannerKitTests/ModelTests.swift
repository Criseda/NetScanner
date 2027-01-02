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
                Name\tIP Address\tManufacturer\tMAC Address\tFound Via\tOpen Ports\tFound At\tKind
                gateway\t10.0.0.1\tExample Networks\t00:50:56:a1:b2:c3\tSSDP\t4, 80 HTTP\t\(time)\tRouter
                \t10.0.0.2\t\t\tARP\tNone open\t\(time)\t
                \t10.0.0.3\t\t\tTCP\t\t\(time)\t

                """)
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
