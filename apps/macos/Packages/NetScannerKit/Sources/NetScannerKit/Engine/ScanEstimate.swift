import Foundation

/// How long a port scan can take, to decide whether it is worth a
/// question first.
///
/// Without a fixed timeout the engine learns a short wait from the host,
/// so even all 65,535 ports usually finish in well under a minute. A fixed
/// timeout is waited out in full by every probe that gets no answer, so a
/// long one makes a wide scan slow. The Windows app has the same rules.
public enum ScanEstimate {
    /// Port probes the engine starts a scan with, and the most it keeps
    /// in flight (`OPENING_PACE` and `MAX_IN_FLIGHT` in the engine's
    /// `src/core/connects.zig`). Without answers it doubles them each round.
    static let openingProbes = 256
    static let parallelProbes = 1024

    /// A port scan that could take longer than this asks first.
    static let slowPortScan = Duration.seconds(60)

    /// How long a port scan with a fixed timeout takes when no port
    /// answers: each round of probes waits the full timeout. Nil without
    /// one: the engine decides the wait as it scans.
    static func worstCasePortScan(of ports: PortRange, timeout: ProbeTimeout?) -> Duration? {
        guard let timeout else { return nil }
        var rounds = 0
        var left = ports.count
        var probes = openingProbes
        while left > 0 {
            left -= probes
            probes = min(2 * probes, parallelProbes)
            rounds += 1
        }
        return .milliseconds(rounds * timeout.milliseconds)
    }

    /// What to tell the user before a port scan that a fixed timeout
    /// could make slow, or nil when the scan can just start.
    public static func slowPortScanWarning(for ports: PortRange, timeout: ProbeTimeout?) -> String? {
        guard let timeout, let worst = worstCasePortScan(of: ports, timeout: timeout),
            worst > slowPortScan
        else { return nil }
        // Always "ports": up to 256 of them never take over a minute.
        return String(
            localized:
                "With a fixed timeout of \(timeout.milliseconds.formatted()) ms per port, scanning \(ports.count.formatted()) ports could take up to \(describe(worst)). Clear the timeout in the scan options to let NetScanner learn the wait from the host, which is usually much faster.",
            bundle: .module)
    }

    /// A rough length for people: "32 seconds", "about 2 minutes".
    static func describe(_ duration: Duration) -> String {
        let seconds = duration / .seconds(1)
        if seconds < 90 {
            return Duration.seconds(max(1, seconds.rounded(.toNearestOrEven)))
                .formatted(.units(allowed: [.seconds], width: .wide))
        }
        let minutes = seconds / 60
        let length =
            if minutes < 90 {
                Duration.seconds(60 * minutes.rounded(.toNearestOrEven))
                    .formatted(.units(allowed: [.minutes], width: .wide))
            } else {
                duration.formatted(
                    .units(allowed: [.hours], width: .wide, fractionalPart: .init(lengthLimits: 0...1)))
            }
        return String(localized: "about \(length)", bundle: .module)
    }
}
