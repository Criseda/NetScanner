import Foundation

/// The scan whose devices are listed, as far as the summary needs it.
public struct ListedScan: Hashable, Sendable {
    public let range: Subnet
    /// Nil while it runs.
    public private(set) var endedAt: Date?
    /// False for a scan that was stopped or failed: it does not say how
    /// many devices there are.
    public private(set) var isComplete: Bool
    /// Whether its devices were compared with an earlier scan. Without
    /// that, none is known to be new.
    public internal(set) var isCompared: Bool
    /// Whether it looked up what every device is. Without that,
    /// "unidentified" says nothing.
    public private(set) var isIdentified: Bool

    /// A scan that starts now.
    public init(of range: Subnet) {
        self.range = range
        endedAt = nil
        isComplete = false
        isCompared = false
        isIdentified = false
    }

    /// The scan of an earlier launch. Older files do not say what it
    /// compared and identified, so nothing is claimed.
    init?(_ saved: SavedScan) {
        guard let range = try? Subnet(validating: saved.subnet) else { return nil }
        self.init(
            of: range, savedAt: saved.scannedAt, isCompared: saved.isCompared ?? false,
            isIdentified: saved.isIdentified ?? false)
    }

    /// A complete scan of an earlier launch.
    public init(of range: Subnet, savedAt: Date, isCompared: Bool, isIdentified: Bool) {
        self.range = range
        endedAt = savedAt
        isComplete = true
        self.isCompared = isCompared
        self.isIdentified = isIdentified
    }

    /// A new scan brings the list up to date. Until it is complete, and for
    /// good when it ends early, the devices it adds are neither compared
    /// nor identified.
    mutating func startUpdate() {
        isCompared = false
        isIdentified = false
    }

    /// `identifies` is whether the scan was asked to identify devices. It
    /// does so last, so one that ended early did not.
    mutating func end(at date: Date, isComplete: Bool, identifies: Bool) {
        endedAt = date
        self.isComplete = isComplete
        isIdentified = isComplete && identifies
    }
}
