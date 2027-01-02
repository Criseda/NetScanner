import Foundation

/// What the last finished scan of a network and range found, and what
/// earlier ones did.
public struct SavedScan: Codable, Hashable, Sendable {
    /// The network it was on, see ``HostPlace/networkID(subnet:routerMAC:)``.
    public let network: String
    /// The range, by its network address.
    public let subnet: String
    public let scannedAt: Date
    /// All scans of it so far used ping, which misses what the usual
    /// method finds. Those devices are no news when that is used for the
    /// first time.
    let isPingOnly: Bool
    /// Whether an earlier scan had looked at the whole range, to tell what
    /// is new. Nil in older files, which do not say.
    var isCompared: Bool?
    /// Whether the last scan identified its devices. Nil in older files.
    var isIdentified: Bool?
    var devices: [SavedDevice]

    public var hosts: [DiscoveredHost] { devices.filter { !$0.isMissing }.compactMap(\.host) }

    /// Known devices that the last scan did not see. `foundAt` is when one
    /// last did.
    public var notSeen: [DiscoveredHost] { devices.filter(\.isMissing).compactMap(\.host) }

    /// Whether the Mac is still on the network of this scan. macOS forgets
    /// the router's MAC address at times, and may not know it yet right
    /// after a change. While that is so, being on the same subnet counts:
    /// that the Mac has left shows otherwise, as it has no network then.
    public func isStillHere(on networks: NetworkSnapshot) -> Bool {
        guard let range = try? Subnet(validating: subnet) else { return false }
        return networks.place(of: range).network.map { $0 == network }
            ?? SubnetOffer.isAttached(subnet, to: networks.networks)
    }

    fileprivate func covers(_ device: SavedDevice) -> Bool {
        guard let range = try? Subnet(validating: subnet), let ip = IPv4(device.ip) else { return false }
        return range.contains(ip)
    }

    fileprivate func covers(_ other: Subnet) -> Bool {
        (try? Subnet(validating: subnet))?.contains(other) ?? false
    }
}

/// What a scan says compared with the earlier ones of its network.
public struct ScanChanges: Hashable, Sendable {
    /// When the devices that were new, now or lately, first showed up.
    public let firstSeen: [IPv4: Date]
    public let notSeen: [DiscoveredHost]
    /// Whether an earlier scan had looked at the whole range. If not, that
    /// no device is new says nothing.
    public let isCompared: Bool
}

/// One device in the file. Its kind and source are saved by the engine's
/// own ids, so that one this version does not know is kept as it is.
struct SavedDevice: Codable, Hashable, Sendable {
    var ip: String
    var source: String
    var foundAt: Date
    var hostname: String?
    var macAddress: String?
    var vendor: String?
    var kind: String?
    var firstSeen: Date?
    /// The MAC address it had when it was last identified, for a device
    /// whose own the last scan did not get. Without it, one scan with
    /// "Identify Devices" off would make every device a stranger to the
    /// next.
    var earlierMACAddress: String?
    var isMissing = false

    init(_ host: DiscoveredHost) {
        ip = host.ip.description
        source = host.source.engineValue
        foundAt = host.foundAt
        hostname = host.hostname
        macAddress = host.macAddress
        vendor = host.vendor
        kind = host.kind?.engineValue
    }

    var host: DiscoveredHost? {
        guard let address = IPv4(ip) else { return nil }
        var host = DiscoveredHost(
            ip: address, source: HostSource(engineValue: source), foundAt: foundAt,
            hostname: hostname, macAddress: macAddress, vendor: vendor,
            kind: DeviceKind(engineValue: kind))
        host.firstSeen = firstSeen
        return host
    }
}

/// The last devices of each network, kept between launches. They are only
/// returned on the network they were found on.
///
/// The file is read each time: it is needed once per launch and scan.
public struct SavedScans: Sendable {
    private let file: SavedFile<[SavedScan]>
    private let now: @Sendable () -> Date

    public init(folder: URL, now: @escaping @Sendable () -> Date = { .now }) {
        file = SavedFile(url: folder.appending(path: "devices.json"))
        self.now = now
    }

    /// `network` is nil when it cannot be recognised: then nothing is
    /// known to be from it.
    public func scan(of subnet: Subnet, on network: String?) -> SavedScan? {
        guard let network else { return nil }
        return load()?.first { $0.network == network && $0.subnet == subnet.normalized.description }
    }

    /// Takes the place of the last scan of this network and range. What
    /// that one knew and this one did not see is kept. Returns what
    /// changed, or nil when the scan could not be saved with its network.
    /// `identified` is whether the scan was asked to identify devices.
    @discardableResult
    public func record(
        _ hosts: [DiscoveredHost], of subnet: Subnet, on network: String?, usedPing: Bool = false,
        identified: Bool = false
    ) -> ScanChanges? {
        // The scans of other networks must not go because the file could
        // not be read.
        guard let network, var scans = load() else { return nil }
        let range = subnet.normalized.description
        let ofNetwork = scans.filter { $0.network == network }
        let last = ofNetwork.first { $0.subnet == range }
        let comparable = ofNetwork.filter { usedPing || !$0.isPingOnly }
        let isCompared = comparable.contains { $0.covers(subnet) }

        var found = hosts.sorted { $0.ip < $1.ip }.map(SavedDevice.init)
        var missing = DeviceChanges.apply(
            to: &found, known: last?.devices ?? [],
            elsewhere: ofNetwork.filter { $0.subnet != range }.flatMap(\.devices),
            wasLookedAt: { device in comparable.contains { $0.covers(device) } },
            now: now())
        for index in missing.indices { missing[index].isMissing = true }

        scans.removeAll { $0.network == network && $0.subnet == range }
        let scan = SavedScan(
            network: network, subnet: range, scannedAt: now(),
            isPingOnly: usedPing && last?.isPingOnly != false, isCompared: isCompared,
            isIdentified: identified, devices: found + missing)
        if !scan.devices.isEmpty { scans.append(scan) }
        file.save(scans)

        return ScanChanges(
            firstSeen: Dictionary(
                scan.hosts.compactMap { host in host.firstSeen.map { (host.ip, $0) } },
                uniquingKeysWith: { first, _ in first }),
            notSeen: scan.notSeen, isCompared: isCompared)
    }

    /// Old results go from the disk whichever network the Mac is on.
    public func forgetOld() {
        _ = load()
    }

    /// False when the results are still on the disk.
    public func clear() -> Bool { file.delete() }

    /// Nil when the file cannot be read now.
    private func load() -> [SavedScan]? {
        let all: [SavedScan]
        do { all = try file.load() ?? [] } catch { return nil }
        // A device that stays away is forgotten as well, and a range goes
        // with its last device: nothing is left to compare with.
        let recent = all.compactMap { scan -> SavedScan? in
            var scan = scan
            scan.devices.removeAll { isOld($0.foundAt) }
            return isOld(scan.scannedAt) || scan.devices.isEmpty ? nil : scan
        }
        if recent != all { file.save(recent) }
        return recent
    }

    private func isOld(_ date: Date) -> Bool {
        now().timeIntervalSince(date) > SavedFile<[SavedScan]>.maxAge
    }
}
