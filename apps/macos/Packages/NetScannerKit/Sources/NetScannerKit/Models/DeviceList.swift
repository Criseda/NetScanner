import Foundation

/// The devices on the Discovery screen: those of an earlier launch, those
/// of the last scan, or the first turning into the second while a scan of
/// the same network runs.
public struct DeviceList: Sendable {
    public private(set) var hosts: [IPv4: DiscoveredHost] = [:]

    /// Devices of earlier scans that the last one did not see.
    public private(set) var notSeen: [DiscoveredHost] = []

    /// The saved scan that the list is from; nil once a scan has finished.
    public private(set) var savedScan: SavedScan?

    /// What the running scan has found, or the last one did.
    public private(set) var found: Set<IPv4> = []

    /// Devices found again whose name is still the saved one.
    private var unidentified: Set<IPv4> = []

    public init() {}

    /// Lists an earlier scan, or nothing.
    public mutating func show(_ scan: SavedScan?) {
        self = DeviceList()
        savedScan = scan
        for host in scan?.hosts ?? [] { hosts[host.ip] = host }
        notSeen = scan?.notSeen ?? []
    }

    /// `updating`: the scan is of the same network and range as the saved
    /// list, which stays until the new one is complete.
    public mutating func startScan(updating: Bool) {
        if updating {
            found = []
            unidentified = []
        } else {
            self = DeviceList()
        }
    }

    /// Takes over what an event says about a device. False when it says
    /// nothing new. `knownPorts` gives the last port scan of a device.
    public mutating func apply(_ event: EngineEvent, knownPorts: (DiscoveredHost) -> PortRecord?) -> Bool {
        switch event {
        case .hostFound(let ip, let source) where !found.contains(ip):
            found.insert(ip)
            var host = DiscoveredHost(ip: ip, source: source)
            if let saved = hosts[ip] {
                host.hostname = saved.hostname
                host.macAddress = saved.macAddress
                host.vendor = saved.vendor
                host.kind = saved.kind
                host.firstSeen = saved.firstSeen
                unidentified.insert(ip)
            }
            host.apply(knownPorts(host))
            hosts[ip] = host
            return true
        case .hostDetail(let detail):
            guard var host = hosts[detail.ip] else { return false }
            host.apply(detail)
            unidentified.remove(detail.ip)
            if let mac = detail.macAddress {
                notSeen.removeAll { $0.ip == detail.ip && $0.macAddress == mac }
            }
            // The MAC address can show that it is another device.
            host.apply(knownPorts(host))
            hosts[detail.ip] = host
            return true
        default:
            return false
        }
    }

    /// The Mac changed networks during the scan, so what it found can be
    /// of either. A saved list goes back to what it was before.
    public mutating func discardScan() {
        if let savedScan { show(savedScan) }
    }

    /// The scan is complete: only what it found stays. A device that was
    /// not identified this time can be another one, so it loses the saved
    /// name.
    public mutating func finishScan() {
        hosts = hosts.filter { found.contains($0.key) }
        for ip in unidentified {
            hosts[ip]?.apply(HostDetail(ip: ip, hostname: nil, macAddress: nil, vendor: nil))
        }
        unidentified = []
        savedScan = nil
        show(nil as ScanChanges?)
    }

    /// Marks the devices that are new, and lists those not seen. Nil takes
    /// both away.
    public mutating func show(_ changes: ScanChanges?) {
        for ip in hosts.keys { hosts[ip]?.firstSeen = changes?.firstSeen[ip] }
        notSeen = changes?.notSeen ?? []
    }

    /// False when nothing changed.
    public mutating func setKnownPorts(_ knownPorts: (DiscoveredHost) -> PortRecord?) -> Bool {
        let before = hosts
        for (ip, host) in before { hosts[ip]?.apply(knownPorts(host)) }
        return hosts != before
    }
}
