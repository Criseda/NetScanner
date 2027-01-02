import Foundation
import NetScannerKit

/// State of the Port Scan screen: the form, the open ports found, and
/// how they are sorted and filtered.
@Observable
final class PortScanModel {
    let activity = ScanActivity()

    // MARK: Form

    var hostText = ""
    var rangeText = UserDefaults.standard.string(forKey: PortScanDefaults.rangeKey) ?? PortScanDefaults.range

    /// The timeout typed in the scan options, in place of the one from
    /// Settings. Nil follows Settings; empty is automatic.
    var timeoutOverride: String?

    /// The parsed form, or the first reason it cannot be scanned.
    var validatedOptions: Result<PortScanOptions, InputError> {
        Result { () throws(InputError) in
            guard let host = IPv4(hostText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw .invalidAddress
            }
            return PortScanOptions(
                host: host,
                ports: try PortRange(validating: rangeText),
                timeout: try ProbeTimeout.parse(timeoutOverride ?? PortScanDefaults.timeoutText))
        }
    }

    /// Why the scan in the form could be slow, or nil when it is not.
    var slowScanWarning: String? {
        guard case .success(let options) = validatedOptions else { return nil }
        return ScanEstimate.slowPortScanWarning(for: options.ports, timeout: options.timeout)
    }

    /// Set when a scan was requested that could be slow, so that the user
    /// should confirm it first; the window asks, whichever screen shows.
    var needsSlowScanConfirmation = false

    /// Hosts scanned before, kept between launches.
    private(set) var recentHosts = RecentHosts(
        saved: UserDefaults.standard.stringArray(forKey: PortScanDefaults.recentHostsKey) ?? []
    ) {
        didSet { UserDefaults.standard.set(recentHosts.saved, forKey: PortScanDefaults.recentHostsKey) }
    }

    /// For a port scan that runs in the inspector.
    func addRecentHost(_ host: IPv4) {
        recentHosts.add(host)
    }

    func clearRecentHosts() {
        recentHosts = RecentHosts()
    }

    /// The host of the scan that produced the current results.
    private(set) var scannedHost: IPv4?

    /// Whether that host has answered nothing and is not on a network of
    /// this Mac: why there are no ports. False again once it answers.
    private(set) var isOffNetwork = false

    // MARK: Results

    private var portsByNumber: [UInt16: OpenPort] = [:]

    private(set) var visiblePorts: [OpenPort] = []

    var portCount: Int { portsByNumber.count }

    /// As on Discovery: no headings over an empty table.
    var showsColumnHeaders: Bool { portCount > 0 || activity.isRunning }

    var searchText = "" {
        didSet { refreshVisiblePorts() }
    }

    var sortOrder: [OpenPortComparator] = [OpenPortComparator(.port)] {
        didSet { refreshVisiblePorts() }
    }

    var selection: Set<UInt16> = []

    var selectedPorts: [OpenPort] {
        visiblePorts.filter { selection.contains($0.port) }
    }

    /// The results being exported, while the save panel is open.
    var exportedCSV: CSVDocument?

    func exportCSV() {
        guard let scannedHost else { return }
        exportedCSV = CSVDocument(text: ResultExport.csv(visiblePorts, host: scannedHost))
    }

    // MARK: Lifecycle

    /// Starts a scan of the form's host and ports, replacing the results.
    /// `completion` gets the result once the scan finishes (not
    /// when it is stopped or fails), so other screens can show it.
    /// `confirmed` skips the question asked before a slow scan.
    func scan(
        with engine: ScanEngine, confirmed: Bool = false,
        completion: @escaping (IPv4, PortScanResult) -> Void
    ) {
        guard case .success(let options) = validatedOptions else { return }
        guard confirmed || slowScanWarning == nil else {
            needsSlowScanConfirmation = true
            return
        }
        recentHosts.add(options.host)
        portsByNumber = [:]
        selection = []
        scannedHost = options.host
        isOffNetwork = false
        refreshVisiblePorts()

        activity.run(.portScan(options), with: engine) { [weak self] batch in
            guard let self else { return }
            apply(batch)
            // Silence from out of reach says nothing about the device's ports.
            if batch.contains(where: \.isPortScanSummary), !isOffNetwork {
                completion(
                    options.host,
                    PortScanResult(
                        openPorts: portsByNumber.values.sorted { $0.port < $1.port },
                        scannedPorts: options.ports))
            }
        }
    }

    func stop() {
        activity.stop()
    }

    /// Fills in the host of the next scan. The ports of another host go,
    /// as they would seem to be its own. Those of a running scan stay.
    func fillIn(_ host: IPv4) {
        hostText = host.description
        guard scannedHost != host, !activity.isRunning else { return }
        portsByNumber = [:]
        selection = []
        scannedHost = nil
        isOffNetwork = false
        activity.reset()
        refreshVisiblePorts()
    }

    // MARK: - Private

    private func apply(_ batch: [EngineEvent]) {
        var changed = false
        for event in batch {
            switch event {
            case .portFound(let port):
                portsByNumber[port.port] = port
                changed = true
            case .offNetwork:
                isOffNetwork = true
            case .answered:
                isOffNetwork = false
            case .portScanFinished(let openPorts, _):
                // Every port already streamed with its name; this only
                // fills gaps, should a line ever be missed.
                for number in openPorts where portsByNumber[number] == nil {
                    portsByNumber[number] = OpenPort(port: number)
                    changed = true
                }
            default:
                continue
            }
        }
        if changed { refreshVisiblePorts() }
    }

    private func refreshVisiblePorts() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty ? Array(portsByNumber.values) : portsByNumber.values.filter { $0.matches(query) }
        visiblePorts = matching.sorted(using: sortOrder)
    }
}

/// Defaults for new port scans, set in Settings.
enum PortScanDefaults {
    static let rangeKey = "portScan.defaultRange"
    static let timeoutKey = "portScan.defaultTimeout"
    static let recentHostsKey = "portScan.recentHosts"
    /// Every port, as in the Windows app: what people look for at home is
    /// often above 1024. Ports are listed as they are found.
    static let range = PortRange.all.description

    /// Empty means automatic: the engine learns the wait per host.
    static var timeoutText: String {
        UserDefaults.standard.string(forKey: timeoutKey) ?? ""
    }
}

extension EngineEvent {
    fileprivate var isPortScanSummary: Bool {
        if case .portScanFinished = self { true } else { false }
    }
}
