import Foundation

/// The result of one port scan.
public struct PortRecord: Hashable, Sendable {
    public let ip: IPv4
    /// Where the host was then.
    public let place: HostPlace
    public let scannedAt: Date
    /// Open ports, ascending.
    public let openPorts: [OpenPort]
    /// The ports it looked at, if the file says so.
    public let scannedPorts: PortRange?
}

/// Port results of earlier scans, kept between launches. An address is a
/// different device on every network, so a result belongs to the network
/// it was found on and is only returned there, for the same device.
public struct PortHistory: Sendable {
    private struct Key: Hashable, Sendable {
        /// Nil when the network cannot be recognised. Such a result is
        /// not saved, and only lasts while the way to the host stays.
        let network: String?
        let ip: IPv4
    }

    private var records: [Key: PortRecord] = [:]

    /// The file is there but could not be read. Until it can, nothing is
    /// saved: that would take the place of results nobody has seen.
    private var isUnread = false

    /// How often the history was cleared. A scan keeps the number from its
    /// start, for `record` to tell that it was cleared since.
    public private(set) var clearCount = 0

    private let file: SavedFile<[SavedPortRecord]>
    private let now: @Sendable () -> Date

    public init(folder: URL, now: @escaping @Sendable () -> Date = { .now }) {
        file = SavedFile(url: folder.appending(path: "ports.json"))
        self.now = now
        // Forgotten means gone from the disk, too.
        if let saved = load(), records.count < saved { save() }
    }

    /// Adds what the file has, without touching newer results. Returns how
    /// many that were, or nil when it cannot be read.
    private mutating func load() -> Int? {
        let saved: [SavedPortRecord]
        do { saved = try file.load() ?? [] } catch {
            isUnread = true
            return nil
        }
        isUnread = false
        for record in saved.compactMap(\.record) where !isExpired(record) {
            let key = Key(network: record.place.network, ip: record.ip)
            if records[key] == nil { records[key] = record }
        }
        return saved.count
    }

    /// Keeps the result of a scan of the device that had `ip` and
    /// `macAddress` when it started. `listed` is what the list has at that
    /// address now. Returns false, and keeps nothing, if that is another
    /// device, or if the history was cleared since `clearCount` was read:
    /// the user wants nothing kept of what was done before.
    @discardableResult
    public mutating func record(
        _ result: PortScanResult, of ip: IPv4, at place: HostPlace, macAddress: String? = nil,
        listed: DiscoveredHost? = nil, clearCount: Int? = nil
    ) -> Bool {
        if let clearCount, clearCount != self.clearCount { return false }
        let macAddress = macAddress ?? place.macAddress
        if let listed, !listed.canHave(macAddress: macAddress) { return false }
        var place = place
        place.macAddress = macAddress ?? listed?.macAddress
        records[Key(network: nil, ip: ip)] = nil
        records[Key(network: place.network, ip: ip)] = PortRecord(
            ip: ip, place: place, scannedAt: now(),
            openPorts: result.openPorts.sorted { $0.port < $1.port }, scannedPorts: result.scannedPorts)
        save()
        return true
    }

    /// The result for a device of the list, whose MAC address can be known
    /// from a scan when macOS has forgotten it. To be asked again when that
    /// arrives: it can show that the address is another device's now.
    public func record(of host: DiscoveredHost, at place: HostPlace) -> PortRecord? {
        guard let record = record(of: host.ip, at: place), host.canHave(macAddress: record.place.macAddress)
        else { return nil }
        return record
    }

    /// The result for this address at this place, unless another device
    /// has the address now.
    public func record(of ip: IPv4, at place: HostPlace) -> PortRecord? {
        // One without a network is the newer one (see `record`). It also
        // counts once the network has been recognised after all.
        var found = records[Key(network: nil, ip: ip)]
        if place.route == nil || found?.place.route != place.route { found = nil }
        if found == nil, let network = place.network { found = records[Key(network: network, ip: ip)] }
        guard let found, !isExpired(found),
            !HostPlace.areDifferent(found.place.macAddress, place.macAddress)
        else { return nil }
        return found
    }

    /// After a network change: an unrecognised network that is reached in
    /// another way may be another one.
    public mutating func forgetUnrecognised(placeOf: (IPv4) -> HostPlace) {
        records = records.filter { key, record in
            key.network != nil || placeOf(key.ip).route == record.place.route
        }
    }

    /// False when the results are still on the disk.
    public mutating func clear() -> Bool {
        clearCount += 1
        records = [:]
        let isGone = file.delete()
        isUnread = isUnread && !isGone
        return isGone
    }

    private func isExpired(_ record: PortRecord) -> Bool {
        now().timeIntervalSince(record.scannedAt) > SavedFile<[SavedPortRecord]>.maxAge
    }

    private mutating func save() {
        if isUnread, load() == nil { return }
        file.save(
            records.values.filter { $0.place.network != nil && !isExpired($0) }
                .sorted { ($0.ip, $0.place.network ?? "") < ($1.ip, $1.place.network ?? "") }
                .map(SavedPortRecord.init))
    }
}

/// One result in the file.
private struct SavedPortRecord: Codable, Sendable {
    struct Port: Codable, Sendable {
        let port: UInt16
        let service: String?
        let iana: String?
        let description: String?
        let category: String?
        let web: String?
    }

    let ip: String
    let network: String
    let macAddress: String?
    let scannedAt: Date
    let openPorts: [Port]
    /// As "1-1024".
    let scannedPorts: String?

    init(_ record: PortRecord) {
        ip = record.ip.description
        network = record.place.network ?? ""
        macAddress = record.place.macAddress
        scannedAt = record.scannedAt
        openPorts = record.openPorts.map {
            Port(
                port: $0.port, service: $0.service, iana: $0.iana, description: $0.description,
                category: $0.category?.engineValue, web: $0.web?.rawValue)
        }
        scannedPorts = record.scannedPorts?.description
    }

    /// Nil when it does not say its network: it could be from any.
    var record: PortRecord? {
        guard let address = IPv4(ip), !network.isEmpty else { return nil }
        return PortRecord(
            ip: address, place: HostPlace(network: network, macAddress: macAddress, route: nil),
            scannedAt: scannedAt,
            openPorts: openPorts.map {
                OpenPort(
                    port: $0.port, service: $0.service, iana: $0.iana, description: $0.description,
                    category: PortCategory(engineValue: $0.category),
                    web: $0.web.flatMap(WebScheme.init(rawValue:)))
            },
            scannedPorts: scannedPorts.flatMap { try? PortRange(validating: $0) })
    }
}
