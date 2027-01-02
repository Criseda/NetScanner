import Foundation

/// The latest progress of a scan, and the times that the time left is
/// worked out from.
public struct ProgressTracker: Hashable, Sendable {
    public private(set) var progress: ScanProgress?

    public private(set) var phaseStarted: Date
    private var reportedAt: Date

    /// The first phase begins with the scan, not with its first report:
    /// the engine reports nothing until the first probes are settled, and
    /// that takes a whole timeout when nobody answers.
    public init(scanStarted: Date) {
        phaseStarted = scanStarted
        reportedAt = scanStarted
    }

    /// Keeps `new` and returns true, unless it is stale. The engine may
    /// skip counts, and a new phase restarts from its own zero, so only a
    /// lower count in the same phase is stale.
    @discardableResult
    public mutating func update(_ new: ScanProgress, at now: Date) -> Bool {
        if let progress {
            if progress.phase != new.phase {
                phaseStarted = now
            } else if new.done < progress.done {
                return false
            }
        }
        progress = new
        reportedAt = now
        return true
    }

    /// Time left in the phase, or nil when it is too early to tell.
    ///
    /// It is worked out when progress is reported and counts down from
    /// there. Probes that get no answer end a whole round at a time, so
    /// with a long timeout there are seconds between two reports, and
    /// working it out again in between would make it go up.
    func remaining(at now: Date) -> Duration? {
        guard let left = progress?.remaining(after: duration(from: phaseStarted, to: reportedAt)) else {
            return nil
        }
        return max(.zero, left - duration(from: reportedAt, to: now))
    }

    /// The time left for a status line: "about 20 sec left".
    public func timeLeftText(at now: Date) -> String {
        if let remaining = remaining(at: now) { return ScanProgress.timeLeftText(remaining) }
        guard let progress, progress.done == progress.total else { return ScanProgress.estimatingText }
        return ScanProgress.almostDoneText
    }

    private func duration(from start: Date, to end: Date) -> Duration {
        .seconds(end.timeIntervalSince(start))
    }
}
