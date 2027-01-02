import Foundation
import Testing

@testable import NetScannerKit

/// The same cases as `DiagnosticsTests.cs` of the Windows app.
@Suite("Diagnostics") @MainActor
struct DiagnosticsTests {
    @Test func leavesOutNamesAndAddressesButNotWhichIsWhich() {
        let text = Diagnostics.redacted(
            #"""
            ns -s 192.168.1.0/24 --json
            {"type":"start","mode":"subnet","cidr":"192.168.1.0/24","first":"192.168.1.0","last":"192.168.1.255"}
            {"type":"host","ip":"192.168.1.7","source":"tcp"}
            {"type":"host_detail","ip":"192.168.1.7","hostname":"Anna's \"old\" PC","mac":"00:11:32:AA:bb:cc","vendor":"Synology Incorporated","kind":"nas"}
            {"type":"host_detail","ip":"192.168.1.8","hostname":"ip-192-168-1-8","mac":"00-11-32-aa-bb-cd","vendor":null}
            {"type":"host_detail","ip":"192.168.1.9","hostname":null,"mac":"00:11:32:aa:bb:cc","vendor":null}
            """#)
        #expect(
            text == #"""
                ns -s ip-1/24 --json
                {"type":"start","mode":"subnet","cidr":"ip-1/24","first":"ip-1","last":"ip-2"}
                {"type":"host","ip":"ip-3","source":"tcp"}
                {"type":"host_detail","ip":"ip-3","hostname":"name-1","mac":"mac-1","vendor":"Synology Incorporated","kind":"nas"}
                {"type":"host_detail","ip":"ip-4","hostname":"name-2","mac":"mac-2","vendor":null}
                {"type":"host_detail","ip":"ip-5","hostname":null,"mac":"mac-1","vendor":null}
                """#)
    }

    @Test(arguments: [
        ("error: no route to 10.0.0.1.", "error: no route to ip-1."),
        ("10.0.0.1:443", "ip-1:443"),
        ("10.0.0.1 10.0.0.2,10.0.0.1", "ip-1 ip-2,ip-1"),
        ("Engine: ns v2.0.0", "Engine: ns v2.0.0"),
        ("macOS Version 26.0.1 (Build 25A362), arm64", "macOS Version 26.0.1 (Build 25A362), arm64"),
    ])
    func leavesVersionsAndPorts(text: String, expected: String) {
        #expect(Diagnostics.redacted(text) == expected)
    }

    @Test(arguments: [
        (#"{"ip":"10.0.0.1","hostname":"Anna's P"#, #"{"ip":"ip-1","hostname":"(cut off)"#),
        (#"{"ip":"10.0.0.1","hostname":"Anna's \"old\" P"#, #"{"ip":"ip-1","hostname":"(cut off)"#),
        (#"{"ip":"10.0.0.1","hostname":"Anna's \"#, #"{"ip":"ip-1","hostname":"(cut off)"#),
        (#"{"type":"host","ip":"10.0.0"#, #"{"type":"host","ip":"(cut off)"#),
        (#"{"ip":"10.0.0.1","mac":"00:11:32:a"#, #"{"ip":"ip-1","mac":"(cut off)"#),
        (
            "{\"hostname\":\"Anna\na warning\n{\"hostname\":\"nas\"}",
            "{\"hostname\":\"(cut off)\na warning\n{\"hostname\":\"name-1\"}"
        ),
    ])
    func leavesOutAValueThatWasCutOff(text: String, expected: String) {
        #expect(Diagnostics.redacted(text) == expected)
    }

    @Test func leavesOutANameThatStartsWithACombiningMark() {
        #expect(Diagnostics.redacted("{\"hostname\":\"\u{301}anna\"}") == #"{"hostname":"name-1"}"#)
    }

    @Test func leavesOutTheFolderOfTheUser() {
        #expect(
            Diagnostics.withoutUserFolder(
                "missing: /Users/anna/Applications/NetScanner.app", folder: "/Users/Anna")
                == "missing: ~/Applications/NetScanner.app")
    }

    @Test func reportsTheLastScanAndItsError() {
        let screen = Diagnostics()
        let log = screen.scanStarted()
        for line in 1...(EngineLog.maxLines + 2) { log.append("line \(line)") }
        screen.failed(.rejected(message: "It broke at 10.0.0.1"))

        let lines = screen.report(versions: "App 1", isPrivate: true).split(
            separator: "\n", omittingEmptySubsequences: false)
        #expect(
            lines.prefix(7) == [
                "App 1", "", "Error: It broke at ip-1", "", "Output of the last scan:",
                "(2 earlier lines left out)", "line 3",
            ])

        _ = screen.scanStarted()
        #expect(!screen.report(versions: "App 1", isPrivate: false).contains("It broke"))
    }

    @Test func keepsOnlyTheEndOfALongScan() {
        let log = EngineLog()
        let count = EngineLog.maxLines * 5 + 3
        for line in 1...count { log.append("line \(line)") }
        let lines = log.text.split(separator: "\n")
        #expect(lines.count == EngineLog.maxLines + 1)
        #expect(lines[1] == "line \(count - EngineLog.maxLines + 1)")
        #expect(lines.last == "line \(count)")
    }

    @Test func keepsScansOfTwoScreensApart() {
        let discovery = Diagnostics()
        let ports = Diagnostics()
        let discoveryLog = discovery.scanStarted()
        let portsLog = ports.scanStarted()
        discoveryLog.append("discovery line")
        portsLog.append("ports line")
        #expect(Diagnostics.latest === ports)

        discovery.failed(.rejected(message: "No network"))
        #expect(Diagnostics.latest === discovery)
        let report = discovery.report(versions: "App 1", isPrivate: false)
        #expect(report.contains("No network"))
        #expect(report.contains("discovery line"))
        #expect(!report.contains("ports line"))
        #expect(!ports.report(versions: "App 1", isPrivate: false).contains("No network"))
    }

    @Test func aStoppedScanDoesNotWriteToTheNextOne() {
        let screen = Diagnostics()
        let stopped = screen.scanStarted()
        _ = screen.scanStarted()
        stopped.append("late line")
        #expect(!screen.report(versions: "App 1", isPrivate: false).contains("late line"))
    }
}
