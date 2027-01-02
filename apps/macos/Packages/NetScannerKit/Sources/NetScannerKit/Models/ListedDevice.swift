/// A device as it was listed when the user asked for something, to tell
/// whether it still is once that can start. By then, the list can be that
/// of another network with the same addresses.
public struct ListedDevice: Sendable {
    public let host: DiscoveredHost
    /// Where the list was from.
    private let place: HostPlace?

    public init(_ host: DiscoveredHost, at place: HostPlace?) {
        self.host = host
        self.place = place
    }

    /// Whether `other` is the same device, as far as known: one on the same
    /// network, with the same address, whose MAC address is not another.
    public func isSame(as other: ListedDevice) -> Bool {
        guard let place, let otherPlace = other.place, place.isSameNetwork(as: otherPlace) else { return false }
        return host.ip == other.host.ip && host.canHave(macAddress: other.host.macAddress)
    }
}
