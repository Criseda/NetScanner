import Foundation
import Testing

@testable import NetScannerKit

/// The same cases as `ScanEstimateTests` in the Windows app.
@Suite("Port scan estimate")
struct ScanEstimateTests {
    private func ports(_ count: Int) -> PortRange { PortRange(1, UInt16(count)) }

    @Test func neverWarnsWithoutAFixedTimeout() {
        #expect(ScanEstimate.worstCasePortScan(of: .all, timeout: nil) == nil)
        #expect(ScanEstimate.slowPortScanWarning(for: .all, timeout: nil) == nil)
    }

    @Test(arguments: [
        (1, 250, 250),
        (256, 1_500, 1_500),  // the opening round
        (257, 1_500, 3_000),  // a second one, of 512
        (768, 1_500, 3_000),
        (1_024, 1_500, 4_500),  // from here on 1024 a round
        (1_792, 1_500, 4_500),
        (2_048, 1_500, 6_000),
        (65_535, 500, 33_000),  // 66 rounds
        (65_535, 60_000, 3_960_000),  // about an hour
    ])
    func worstCaseIsRoundsOfProbesTimesTimeout(count: Int, timeout: Int, milliseconds: Int) {
        #expect(
            ScanEstimate.worstCasePortScan(of: ports(count), timeout: ProbeTimeout(milliseconds: timeout))
                == .milliseconds(milliseconds))
    }

    @Test(arguments: [
        (65_535, 500, false),  // 33 s
        (65_535, 909, false),  // just under a minute
        (65_535, 1_000, true),  // 66 s
        (65_535, 60_000, true),
        (256, 60_000, false),  // exactly a minute
        (257, 60_000, true),
        (1_024, 20_000, false),  // exactly a minute
        (1_024, 60_000, true),  // three minutes
        (1_024, 500, false),
    ])
    func warnsOnlyPastAMinute(count: Int, timeout: Int, warns: Bool) {
        let warning = ScanEstimate.slowPortScanWarning(
            for: ports(count), timeout: ProbeTimeout(milliseconds: timeout))
        #expect((warning != nil) == warns)
    }

    @Test func warningSaysHowLong() throws {
        let warning = try #require(
            ScanEstimate.slowPortScanWarning(for: .all, timeout: ProbeTimeout(milliseconds: 1_000)))
        #expect(warning.contains("66 seconds"))
    }

    @Test(arguments: [
        (250, "1 second"),
        (32_000, "32 seconds"),
        (128_000, "about 2 minutes"),
        (3_840_000, "about 64 minutes"),
    ])
    func describesLengthsRoughly(milliseconds: Int, expected: String) {
        #expect(ScanEstimate.describe(.milliseconds(milliseconds)) == expected)
    }

    @Test func describesLongScansInHours() {
        // The decimal separator depends on the machine.
        let text = ScanEstimate.describe(.seconds(9_000))
        #expect(text.hasPrefix("about 2"))
        #expect(text.hasSuffix("5 hours"))
    }
}

@Suite("Time left")
struct TimeLeftTests {
    private func ports(_ done: Int) -> ScanProgress { ScanProgress(phase: .ports, done: done, total: 1_000) }

    @Test func extrapolatesOnceThereIsEnoughToGoOn() {
        #expect(ports(250).remaining(after: .seconds(3)) == .seconds(9))
        #expect(ports(250).remaining(after: .seconds(1)) == nil)
        #expect(ports(10).remaining(after: .seconds(5)) == nil)
        #expect(ports(50).remaining(after: .seconds(5)) == .seconds(95))
        #expect(ports(0).remaining(after: .seconds(5)) == nil)
        #expect(ports(1_000).remaining(after: .seconds(5)) == nil)
    }

    @Test func saysItInWords() {
        #expect(ScanProgress.timeLeftText(.seconds(9)) == "about 9 sec left")
        // Rounded up: 69 seconds are two minutes, as on Windows.
        #expect(ScanProgress.timeLeftText(.seconds(69)) == "about 2 min left")
        #expect(ScanProgress.timeLeftText(.seconds(60)) == "about 1 min left")
        #expect(ScanProgress.timeLeftText(.milliseconds(5)) == "about 1 sec left")
    }

    @Test func knowsItsWidestTexts() {
        #expect(ports(3).widestCountText == "100%")
        #expect(ScanProgress(phase: .identify, done: 3, total: 12).widestCountText == "12 of 12")
        #expect(ScanProgress.widestTimeLeftTexts.contains("about 59 min left"))
    }
}

/// The same cases as `ProgressTrackerTests` in the Windows app.
@Suite("Progress tracker")
struct ProgressTrackerTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func ports(_ done: Int) -> ScanProgress { ScanProgress(phase: .ports, done: done, total: 1_000) }

    /// The engine reports nothing until the first probes are settled,
    /// which takes a whole timeout when nobody answers.
    @Test func firstPhaseBeginsWithTheScan() {
        var tracker = ProgressTracker(scanStarted: start)
        tracker.update(ports(10), at: start + 10)
        // A call that changes the tracker cannot be inside #expect.
        let isNew = tracker.update(ports(250), at: start + 11)
        #expect(isNew)
        #expect(tracker.remaining(at: start + 11) == .seconds(33))
    }

    @Test func laterPhasesBeginWithTheirFirstReport() {
        var tracker = ProgressTracker(scanStarted: start)
        tracker.update(ScanProgress(phase: .sweep, done: 254, total: 254), at: start + 20)
        tracker.update(ports(10), at: start + 30)
        tracker.update(ports(250), at: start + 33)
        #expect(tracker.remaining(at: start + 33) == .seconds(9))
    }

    /// A round of probes settles at once, and then nothing is reported
    /// until the next one: the time left must not go up meanwhile.
    @Test func countsDownBetweenReports() {
        var tracker = ProgressTracker(scanStarted: start)
        tracker.update(ports(500), at: start + 10)
        #expect(tracker.remaining(at: start + 10) == .seconds(10))
        #expect(tracker.remaining(at: start + 14) == .seconds(6))
        #expect(tracker.remaining(at: start + 30) == .zero)
    }

    @Test func ignoresALowerCountInTheSamePhase() {
        var tracker = ProgressTracker(scanStarted: start)
        tracker.update(ports(500), at: start + 10)
        let isNew = tracker.update(ports(400), at: start + 12)
        #expect(!isNew)
        #expect(tracker.progress == ports(500))
        #expect(tracker.remaining(at: start + 10) == .seconds(10))
    }

    @Test func saysWhenItCannotTell() {
        var tracker = ProgressTracker(scanStarted: start)
        #expect(tracker.remaining(at: start + 5) == nil)
        tracker.update(ports(10), at: start + 5)
        #expect(tracker.timeLeftText(at: start + 5) == "estimating time left")
        tracker.update(ports(500), at: start + 10)
        #expect(tracker.timeLeftText(at: start + 14) == "about 6 sec left")
        tracker.update(ports(1_000), at: start + 20)
        #expect(tracker.timeLeftText(at: start + 20) == "almost done")
    }
}

@Suite("Recent hosts")
struct RecentHostsTests {
    private func host(_ last: UInt8) -> IPv4 { IPv4(192, 168, 1, last) }

    @Test func putsTheLatestFirstAndOnce() {
        var recent = RecentHosts()
        for last: UInt8 in [1, 2, 3, 1] { recent.add(host(last)) }
        #expect(recent.hosts == [host(1), host(3), host(2)])
    }

    @Test func keepsOnlyTheLatest() {
        var recent = RecentHosts()
        for last: UInt8 in 1...10 { recent.add(host(last)) }
        #expect(recent.hosts.count == RecentHosts.limit)
        #expect(recent.hosts.first == host(10))
        #expect(recent.hosts.last == host(3))
    }

    @Test func survivesSaving() {
        var recent = RecentHosts()
        for last: UInt8 in [1, 2, 3] { recent.add(host(last)) }
        #expect(RecentHosts(saved: recent.saved) == recent)
        #expect(RecentHosts(saved: ["192.168.1.1", "nonsense", "", "192.168.1.1"]).hosts == [host(1)])
    }

    @Test func leavesOutWhatDiscoveryLists() {
        let recent = RecentHosts(saved: ["10.0.0.5", "192.168.1.20"])
        let found = [DiscoveredHost(ip: host(20), source: .tcp, hostname: "nas")]
        #expect(recent.excluding(found) == [IPv4(10, 0, 0, 5)])
        #expect(recent.excluding([]) == recent.hosts)
    }
}
