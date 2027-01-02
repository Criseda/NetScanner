import Foundation

/// What the inspector says of the network while no device is selected:
/// figures of the scan, and facts that stay the same. What is not known is
/// nil, and not shown. The Windows app has the same rules
/// (`NetworkSummary.cs`).
public struct NetworkSummary: Hashable, Sendable {
    /// The devices that the listed scan found.
    public struct DeviceCounts: Hashable, Sendable {
        public let all: Int
        public let new: Int
        /// Nothing says what they are: no name, manufacturer or kind.
        public let unidentified: Int

        public init(all: Int, new: Int, unidentified: Int) {
            self.all = all
            self.new = new
            self.unidentified = unidentified
        }

        public static let none = DeviceCounts(all: 0, new: 0, unidentified: 0)
    }

    public let range: Subnet

    public private(set) var devices: Int?
    public private(set) var new: Int?
    public private(set) var unidentified: Int?
    public private(set) var lastScan: Date?

    /// What System Settings calls the interface.
    public let network: String?
    public let thisMac: IPv4?
    public let router: IPv4?

    /// Nil without a valid subnet.
    ///
    /// - Parameters:
    ///   - subnet: What the next scan is going to look at. The listed scan
    ///     goes first: the figures are its.
    ///   - hasLeft: Whether this Mac left the network of the listed scan.
    ///     Its address and router are then those of another network.
    ///   - connection: How this Mac is connected to a range; nil for one
    ///     that it is not on.
    public init?(
        subnet: Subnet?, scan: ListedScan?, devices: DeviceCounts, hasLeft: Bool = false,
        connection: (Subnet) -> NetworkConnection?
    ) {
        // One that ended early without a device says nothing, so the next
        // scan is what counts.
        let saysNothing = scan?.endedAt != nil && scan?.isComplete == false && devices.all == 0
        let listed = saysNothing ? nil : scan

        guard let range = (listed?.range ?? subnet)?.normalized else { return nil }
        self.range = range

        let current = listed != nil && hasLeft ? nil : connection(range)
        network = current?.name
        thisMac = current?.address
        router = current?.router

        guard let listed else { return }
        self.devices = devices.all
        new = listed.isCompared ? devices.new : nil
        unidentified = listed.isIdentified ? devices.unidentified : nil
        lastScan = listed.endedAt
    }
}
