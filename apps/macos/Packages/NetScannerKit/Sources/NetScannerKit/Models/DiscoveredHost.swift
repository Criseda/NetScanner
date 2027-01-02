import Foundation

/// One live host found by `ns -s`.
///
/// The host arrives first with only its address and how it was seen;
/// hostname, MAC and manufacturer follow after the sweep when device
/// identification is on. Open ports are filled in when the user port
/// scans the host.
public struct DiscoveredHost: Identifiable, Hashable, Sendable {
    public let ip: IPv4
    public let source: HostSource
    public let foundAt: Date
    public var hostname: String?
    public var macAddress: String?
    public var vendor: String?
    /// Nil when the engine cannot tell, or was not asked.
    public var kind: DeviceKind?
    /// Open ports from the latest port scan; nil when never scanned.
    public var openPorts: [OpenPort]?
    /// The ports that scan looked at; nil when never scanned, or unknown.
    public var scannedPorts: PortRange?

    public var id: IPv4 { ip }

    public init(
        ip: IPv4, source: HostSource, foundAt: Date = .now,
        hostname: String? = nil, macAddress: String? = nil, vendor: String? = nil,
        kind: DeviceKind? = nil, openPorts: [OpenPort]? = nil, scannedPorts: PortRange? = nil
    ) {
        self.ip = ip
        self.source = source
        self.foundAt = foundAt
        self.hostname = hostname
        self.macAddress = macAddress
        self.vendor = vendor
        self.kind = kind
        self.openPorts = openPorts
        self.scannedPorts = scannedPorts
    }

    /// The kind of device in words. The app knows which device is this
    /// Mac; the engine does not say.
    public func kindLabel(isThisMac: Bool = false) -> String {
        isThisMac ? String(localized: "This Mac", bundle: .module) : kind?.label ?? DeviceKind.unknownLabel
    }

    /// Shown in place of a missing hostname; see ``DeviceName``.
    public func nameWithoutHostname(isThisMac: Bool = false) -> String {
        DeviceName.withoutHostname(vendor: vendor, kindLabel: kindLabel(isThisMac: isThisMac))
    }

    /// The web pages that a port scan found.
    public var webPages: [URL] {
        (openPorts ?? []).filter(\.isWeb).compactMap { $0.webURL(host: ip) }
    }

    /// The device's address with plain HTTP, where a web page would most
    /// likely be. Nil when one is known, or when a port scan has looked at
    /// port 80 and found none.
    public var possibleWebPage: URL? {
        let lookedAtHTTP = openPorts != nil && scannedPorts?.contains(80) == true
        return webPages.isEmpty && !lookedAtHTTP ? URL(string: "http://\(ip)") : nil
    }

    /// Whether "Open in Browser" has anything to offer.
    public var hasBrowserEntry: Bool { !webPages.isEmpty || possibleWebPage != nil }

    public mutating func apply(_ result: PortScanResult) {
        openPorts = result.openPorts
        scannedPorts = result.scannedPorts
    }

    public mutating func apply(_ detail: HostDetail) {
        hostname = detail.hostname
        macAddress = detail.macAddress
        vendor = detail.vendor
        kind = detail.kind
    }

    /// Everything searchable about the host, for the search field. What
    /// the Name column shows is found even when it is not a hostname.
    public func matches(_ query: String, isThisMac: Bool = false) -> Bool {
        let texts = [
            hostname ?? nameWithoutHostname(isThisMac: isThisMac),
            // Shown even when it has a hostname, as the help of its icon.
            isThisMac ? kindLabel(isThisMac: true) : nil,
            macAddress, vendor, kind?.label, source.label,
        ]
        return ip.description.contains(query)
            || texts.contains { $0?.localizedStandardContains(query) ?? false }
            || (openPorts?.contains { $0.matches(query) } ?? false)
    }
}

/// Identification for one host (`host_detail`), reported after the
/// sweep. Nil fields were not resolved or not requested.
public struct HostDetail: Hashable, Sendable {
    public let ip: IPv4
    public let hostname: String?
    public let macAddress: String?
    public let vendor: String?
    public let kind: DeviceKind?

    public init(
        ip: IPv4, hostname: String?, macAddress: String?, vendor: String?, kind: DeviceKind? = nil
    ) {
        self.ip = ip
        self.hostname = hostname
        self.macAddress = macAddress
        self.vendor = vendor
        self.kind = kind
    }
}
