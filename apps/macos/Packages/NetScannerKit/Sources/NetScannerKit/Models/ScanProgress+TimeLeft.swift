import Foundation

extension ScanProgress {
    /// Time left in this phase, worked out from how far it got so far.
    ///
    /// Nil until there is enough to go on (5% done and 2 seconds in), so
    /// that it does not jump around at the start. The Windows app has the
    /// same rule.
    func remaining(after phaseElapsed: Duration) -> Duration? {
        guard done > 0, done < total, fraction >= 0.05, phaseElapsed >= .seconds(2) else { return nil }
        return phaseElapsed * (Double(total - done) / Double(done))
    }

    /// The widest texts that say how much time is left, and the widest count of
    /// this phase. A view that keeps room for them stays as wide as it is
    /// while the numbers change.
    public static var widestTimeLeftTexts: [String] {
        [
            estimatingText, almostDoneText,
            timeLeftText(.seconds(59)), timeLeftText(.seconds(59 * 60)),
        ]
    }

    public var widestCountText: String {
        ScanProgress(phase: phase, done: total, total: total).countText
    }

    static var estimatingText: String { String(localized: "estimating time left", bundle: .module) }
    static var almostDoneText: String { String(localized: "almost done", bundle: .module) }

    /// "about 20 sec left". Rounded up, so that it never promises too
    /// little.
    static func timeLeftText(_ remaining: Duration) -> String {
        let seconds = max(1, (remaining / .seconds(1)).rounded(.up))
        let length =
            if remaining >= .seconds(60) {
                Duration.seconds(60 * (seconds / 60).rounded(.up))
                    .formatted(.units(allowed: [.minutes], width: .abbreviated))
            } else {
                Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .abbreviated))
            }
        return String(localized: "about \(length) left", bundle: .module)
    }
}
