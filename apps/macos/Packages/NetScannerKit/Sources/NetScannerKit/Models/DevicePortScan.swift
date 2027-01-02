/// A port scan of one device on the Discovery screen: what it found so
/// far, and which device it is of.
///
/// A scan that gets to the end is kept with the device. Until then, and
/// when it was stopped or failed, only this has its ports, so a saved
/// result is never replaced by half of one.
public struct DevicePortScan: Sendable {
    public let device: DiscoveredHost
    /// Where the device was when the scan started.
    private let place: HostPlace
    /// How far it got; stays when the scan is stopped.
    public private(set) var progress: ScanProgress?
    /// Whether every port was scanned.
    public private(set) var isComplete = false
    /// Whether the device has answered nothing and is not on a network of
    /// this Mac: why there are no ports.
    public private(set) var isOffNetwork = false
    /// Whether what it found is worth keeping. Silence from out of reach
    /// says nothing about the device's ports.
    public var hasResult: Bool { isComplete && !isOffNetwork }
    /// Open ports found so far, by number.
    public private(set) var ports: [OpenPort] = []

    public init(of device: DiscoveredHost, at place: HostPlace) {
        self.device = device
        self.place = place
    }

    /// False once the Mac is on another network, where the address is
    /// another device's.
    public func isReached(on networks: NetworkSnapshot) -> Bool {
        place.isSameNetwork(as: networks.place(of: device.ip))
    }

    /// Whether `host` is the device of this scan. A discovery scan makes
    /// new hosts, so this goes by what is known of them: the same address
    /// with another MAC address is another device.
    public func isOf(_ host: DiscoveredHost) -> Bool {
        host.ip == device.ip && host.canHave(macAddress: device.macAddress)
    }

    public mutating func apply(_ batch: [EngineEvent]) {
        var found = Dictionary(ports.map { ($0.port, $0) }, uniquingKeysWith: { first, _ in first })
        for event in batch {
            switch event {
            case .portFound(let port):
                found[port.port] = port
            case .offNetwork:
                isOffNetwork = true
            case .answered:
                isOffNetwork = false
            case .progress(let latest):
                progress = latest
            case .portScanFinished(let openPorts, _):
                // Every port already streamed with its name; this only
                // fills gaps, should a line ever be missed.
                for number in openPorts where found[number] == nil {
                    found[number] = OpenPort(port: number)
                }
                isComplete = true
            default:
                continue
            }
        }
        if found.count != ports.count {
            ports = found.values.sorted { $0.port < $1.port }
        }
    }
}
