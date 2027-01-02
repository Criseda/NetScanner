/// What a finished port scan says about a device.
public struct PortScanResult: Hashable, Sendable {
    public let openPorts: [OpenPort]
    /// The ports it looked at. A port outside them may be open too.
    public let scannedPorts: PortRange

    public init(openPorts: [OpenPort], scannedPorts: PortRange) {
        self.openPorts = openPorts
        self.scannedPorts = scannedPorts
    }
}
