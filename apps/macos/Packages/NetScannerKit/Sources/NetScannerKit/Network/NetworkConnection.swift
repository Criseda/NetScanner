/// How this Mac is connected to a range that it is on.
public struct NetworkConnection: Hashable, Sendable {
    /// What System Settings calls the interface, e.g. "Wi-Fi".
    public let name: String
    /// This Mac's own address there.
    public let address: IPv4
    /// Nil without one, or when it is not known.
    public let router: IPv4?

    public init(name: String, address: IPv4, router: IPv4?) {
        self.name = name
        self.address = address
        self.router = router
    }
}

extension Collection<LocalNetwork> {
    /// The network that `range` is on; nil for one behind a router.
    /// `interface` is the one that leads to the first address of the range
    /// (`en0`), and only a network on that one counts: of a cable and Wi-Fi
    /// on the same network, macOS uses one, and a VPN can take over a part
    /// of a network.
    ///
    /// While the interface is not known, a range is on a network that it is
    /// inside of, but a larger one is on none: the network of a virtual
    /// machine can happen to lie in a range behind the router.
    public func network(of range: Subnet, via interface: String?) -> LocalNetwork? {
        guard let interface else { return first { $0.subnet.contains(range) } }
        return first {
            $0.interfaceName == interface && ($0.subnet.contains(range) || range.contains($0.subnet))
        }
    }
}
