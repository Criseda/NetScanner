/// The hosts of the latest port scans, newest first, so one can be
/// scanned again without typing its address.
public struct RecentHosts: Hashable, Sendable {
    /// As many as the Windows app keeps.
    public static let limit = 8

    public private(set) var hosts: [IPv4] = []

    public init() {}

    /// Restores a saved list. Entries that are not addresses are skipped.
    public init(saved: [String]) {
        for host in saved.compactMap({ IPv4($0) }).reversed() { add(host) }
    }

    /// The form to save, for `init(saved:)`.
    public var saved: [String] { hosts.map(\.description) }

    /// Puts `host` first. One that is already listed moves there.
    public mutating func add(_ host: IPv4) {
        hosts.removeAll { $0 == host }
        hosts.insert(host, at: 0)
        hosts = Array(hosts.prefix(Self.limit))
    }

    /// The recent hosts to list after the devices that Discovery found:
    /// a host that is among those is not listed twice.
    public func excluding(_ found: [DiscoveredHost]) -> [IPv4] {
        let listed = Set(found.map(\.ip))
        return hosts.filter { !listed.contains($0) }
    }
}
