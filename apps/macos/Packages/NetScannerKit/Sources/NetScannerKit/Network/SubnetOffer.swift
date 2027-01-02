/// Which subnet the app puts in the field by itself.
public enum SubnetOffer {
    /// The subnet to offer for the next scan. That of the last session, if
    /// the user typed it. If it was one of this Mac's own networks, only
    /// while the Mac is on it: after that, the same scan would find
    /// nothing. Otherwise the likeliest network, or `current` while the
    /// Mac is on none.
    public static func subnet(
        saved: String, wasAttached: Bool, networks: [LocalNetwork], current: String = ""
    ) -> String {
        if !saved.isEmpty, !wasAttached || isAttached(saved, to: networks) { return saved }
        if let likeliest = networks.first { return likeliest.subnet.description }
        return current.isEmpty ? saved : current
    }

    /// Whether `text` is exactly one of these networks, also when written
    /// with a host's address (192.168.1.20/24).
    public static func isAttached(_ text: String, to networks: [LocalNetwork]) -> Bool {
        guard let subnet = try? Subnet(validating: text) else { return false }
        return networks.contains { $0.subnet.normalized == subnet.normalized }
    }

    /// Whether the app may scan a subnet again without being asked: only
    /// one that this Mac is on now, and none that the user would have to
    /// confirm. That it was scanned before is up to the caller.
    public static func mayRescan(_ text: String, on networks: [LocalNetwork]) -> Bool {
        guard let subnet = try? Subnet(validating: text) else { return false }
        return isAttached(text, to: networks) && subnet.usableHostCount <= Subnet.confirmationHostCount
    }
}
