import Foundation
import NetScannerKit

/// State of the Discovery screen: the form, the hosts found, and how
/// they are sorted, filtered and selected.
@Observable
final class DiscoveryModel {
    let activity = ScanActivity()

    // MARK: Form

    var subnetText = ""

    /// The subnet that the app itself put in the field. While the field
    /// still holds it, it follows the Mac to another network. Once the
    /// user changes it or scans it, it is theirs and stays.
    private var offeredSubnet: String?

    var method: DiscoveryOptions.Method {
        didSet { UserDefaults.standard.set(method.rawValue, forKey: Keys.method) }
    }

    var identifyDevices: Bool {
        didSet { UserDefaults.standard.set(identifyDevices, forKey: Keys.identifyDevices) }
    }

    /// The parsed form, or why it cannot be scanned.
    var validatedSubnet: Result<Subnet, InputError> {
        Result { () throws(InputError) in try Subnet(validating: subnetText) }
    }

    /// Set when a scan was requested for a subnet large enough that the
    /// user should confirm it first; the view asks.
    var needsLargeScanConfirmation = false

    /// The subnet of the scan that produced the current results.
    private(set) var scannedSubnet: Subnet?

    // MARK: Results

    /// The devices of the last scan, in this launch or an earlier one.
    private var list = DeviceList()

    /// The devices of earlier launches, by network.
    private let savedScans: SavedScans

    /// Where the listed devices were found.
    private(set) var place: HostPlace?

    /// What the scan at launch brought up to date, until the user scans.
    private var scanAtLaunch: SavedScan?

    /// Where the running scan is, until its end has been dealt with.
    private var scanWatch: PlaceWatch?

    /// False once the history was cleared during the scan.
    private var mayRecord = true

    /// The scan that the list is from, while that is an earlier launch's.
    var savedScan: SavedScan? { list.savedScan }

    /// Hosts matching the search, in table order. Recomputed only when
    /// the hosts, the search or the sort change, never per render.
    private(set) var visibleHosts: [DiscoveredHost] = []

    /// Devices of earlier scans that the last one did not see, if they
    /// match the search. By address, and not counted as found.
    private var matchingNotSeen: [DiscoveredHost] = []

    /// A running scan has yet to tell who is there, so it has none.
    var visibleNotSeen: [DiscoveredHost] { activity.isRunning ? [] : matchingNotSeen }

    /// Whether there is anything to copy or to export.
    var hasVisibleDevices: Bool { !visibleHosts.isEmpty || !visibleNotSeen.isEmpty }

    var newCount: Int { list.hosts.values.count(where: \.isNew) }

    var hostCount: Int { list.hosts.count }

    /// Those that the running scan has found, without saved ones that did
    /// not answer yet.
    var foundCount: Int { list.found.count }

    /// Headings over nothing make the window look emptier than it is.
    /// They are back once a scan starts, so the first row does not jump,
    /// and stay when a search finds nothing.
    var showsColumnHeaders: Bool { hostCount > 0 || activity.isRunning }

    /// Whether the listed device at `ip` is this Mac.
    func isThisMac(_ ip: IPv4) -> Bool { list.ownAddresses.contains(ip) }

    var searchText = "" {
        didSet { refreshVisibleHosts() }
    }

    var sortOrder: [HostComparator] = [HostComparator(.ip)] {
        didSet { refreshVisibleHosts() }
    }

    var selection: Set<IPv4> = []

    var selectedHosts: [DiscoveredHost] {
        visibleHosts.filter { selection.contains($0.ip) }
    }

    func host(_ ip: IPv4) -> DiscoveredHost? { list.hosts[ip] }

    /// What is known of the listed scan and its network, or else of the
    /// subnet in the form. Nil without a valid one.
    func summary(on networks: NetworkSnapshot) -> NetworkSummary? {
        NetworkSummary(
            subnet: try? validatedSubnet.get(), scan: list.listedScan,
            devices: list.counts, hasLeft: !isOnItsNetwork(networks),
            connection: networks.connection(to:))
    }

    /// Rows of the table for the clipboard, with this Mac called that.
    func rowsText(of hosts: [DiscoveredHost], notSeen: [DiscoveredHost] = []) -> String {
        ResultExport.tabSeparated(hosts, notSeen: notSeen, ownAddresses: list.ownAddresses)
    }

    /// Every device on screen, those not seen included, as in the file.
    func copyAll() {
        SystemActions.copy(rowsText(of: visibleHosts, notSeen: visibleNotSeen))
    }

    /// The results being exported, while the save panel is open.
    var exportedCSV: CSVDocument?

    func exportCSV() {
        exportedCSV = CSVDocument(text: ResultExport.csv(visibleHosts, notSeen: visibleNotSeen))
    }

    // MARK: Lifecycle

    init(networks: NetworkSnapshot, savedScans: SavedScans) {
        self.savedScans = savedScans
        let defaults = UserDefaults.standard
        method = defaults.string(forKey: Keys.method).flatMap(DiscoveryOptions.Method.init) ?? .standard
        identifyDevices = defaults.object(forKey: Keys.identifyDevices) as? Bool ?? true
        offerSubnet(on: networks)
        showSavedScan(on: networks)
    }

    private func offerSubnet(on networks: NetworkSnapshot) {
        let defaults = UserDefaults.standard
        let subnet = SubnetOffer.subnet(
            saved: defaults.string(forKey: Keys.subnet) ?? "",
            wasAttached: defaults.bool(forKey: Keys.subnetWasAttached),
            networks: networks.networks, current: subnetText)
        offeredSubnet = subnet
        subnetText = subnet
    }

    /// Run whenever the Mac may have joined or left a network, and at the
    /// end of a scan.
    func networksChanged(to networks: NetworkSnapshot) {
        // The scan was stopped or failed, or the Mac moved while it updated
        // a saved list: devices of another network must not stay in that.
        if !activity.isRunning, let watch = scanWatch {
            scanWatch = nil
            list.endScanEarly()
            if let place = watch.stayed() {
                // The scan may have been the first to reach the router, by
                // which the network is recognised.
                self.place = place
            } else {
                list.discardScan()
                selection.formIntersection(list.hosts.keys)
            }
            refreshVisibleHosts()
        }
        if subnetText == offeredSubnet { offerSubnet(on: networks) }
        showSavedScan(on: networks)
    }

    /// Starts a scan of the subnet in the form, replacing the results.
    /// `knownPorts` fills in the open ports of earlier port scans.
    func scan(
        with engine: ScanEngine, on networks: NetworkSnapshot, confirmed: Bool = false,
        knownPorts: @escaping (DiscoveredHost) -> PortRecord?
    ) {
        guard case .success(let subnet) = validatedSubnet else { return }
        guard confirmed || subnet.usableHostCount <= Subnet.confirmationHostCount else {
            needsLargeScanConfirmation = true
            return
        }
        offeredSubnet = nil
        scanAtLaunch = nil
        UserDefaults.standard.set(subnetText, forKey: Keys.subnet)
        UserDefaults.standard.set(
            SubnetOffer.isAttached(subnetText, to: networks.networks), forKey: Keys.subnetWasAttached)
        run(subnet, with: engine, on: networks, knownPorts: knownPorts)
    }

    /// Scans the network again when the app opens on it, if its last
    /// devices are on screen. Scanning any other unasked, such as that of
    /// a café, is not ours to decide. Nobody chose this scan, so the last
    /// subnet stays what it was.
    func rescanAtLaunch(
        with engine: ScanEngine, on networks: NetworkSnapshot,
        knownPorts: @escaping (DiscoveredHost) -> PortRecord?
    ) {
        guard DiscoveryDefaults.scansAtLaunch, !activity.isRunning, subnetText == offeredSubnet,
            let saved = list.savedScan, case .success(let subnet) = validatedSubnet,
            SubnetOffer.mayRescan(subnetText, on: networks.networks),
            networks.place(of: subnet).network == saved.network
        else { return }
        scanAtLaunch = saved
        run(subnet, with: engine, on: networks, knownPorts: knownPorts)
    }

    private func run(
        _ subnet: Subnet, with engine: ScanEngine, on networks: NetworkSnapshot,
        knownPorts: @escaping (DiscoveredHost) -> PortRecord?
    ) {
        // A saved list of the same network and range stays until the new one
        // is complete.
        let watch = PlaceWatch(subnet)
        let updatesSaved = list.savedScan.map {
            $0.network == watch.start.network && $0.subnet == subnet.normalized.description
        }
        list.startScan(of: subnet, updating: updatesSaved ?? false, ownAddresses: networks.ownAddresses)
        place = watch.start
        scanWatch = watch
        if list.hosts.isEmpty { selection = [] }
        mayRecord = true
        scannedSubnet = subnet
        refreshVisibleHosts()

        let options = DiscoveryOptions(
            subnet: subnet, method: method, identifyDevices: identifyDevices)
        activity.run(.discovery(options), with: engine) { [weak self] batch in
            guard let self else { return }
            apply(batch, knownPorts: knownPorts)
            if batch.contains(where: \.isSubnetSummary) { finishScan(of: options, watch: watch) }
        }
    }

    /// Runs only for a complete scan. One that was stopped or failed saves
    /// nothing, and leaves a saved list on screen.
    private func finishScan(of options: DiscoveryOptions, watch: PlaceWatch) {
        // What was found while the Mac changed networks can be from either.
        let place = watch.stayed()
        if list.savedScan != nil, place == nil { return }  // See `networksChanged`.
        scanWatch = nil
        list.finishScan(identified: options.identifyDevices)
        selection.formIntersection(list.hosts.keys)
        if let place {
            self.place = place
            if mayRecord {
                list.show(
                    savedScans.record(
                        Array(list.hosts.values), of: options.subnet, on: place.network,
                        usedPing: options.method == .ping, identified: options.identifyDevices))
            }
        }
        refreshVisibleHosts()
    }

    // MARK: Results of an earlier launch

    /// Fills the list with what the last scan of this network found, until
    /// there is a scan. On another network it goes away again.
    private func showSavedScan(on networks: NetworkSnapshot) {
        guard !activity.isRunning else { return }
        // A subnet that the user is typing is not asking for its results.
        let offered = subnetText == offeredSubnet ? (try? validatedSubnet.get()) : nil
        guard let subnet = offered ?? scannedSubnet else { return }
        func isShowing(_ scan: SavedScan) -> Bool {
            scan.subnet == subnet.normalized.description && scan.isStillHere(on: networks)
        }
        if let saved = list.savedScan, isShowing(saved) { return }

        // The results of a scan stay, unless nobody asked for it: then
        // they go like saved ones when the Mac leaves the network.
        if activity.state != .idle, list.savedScan == nil {
            guard let scanned = scanAtLaunch else { return }
            if isShowing(scanned) { return }
            scanAtLaunch = nil
            list.show(nil as SavedScan?)
            activity.reset()
            scannedSubnet = nil
            refreshVisibleHosts()
        }

        let place = networks.place(of: subnet)
        let saved = savedScans.scan(of: subnet, on: place.network)
        guard saved != list.savedScan else { return }
        list.show(saved, ownAddresses: networks.ownAddresses)
        activity.reset()
        self.place = place
        scannedSubnet = saved == nil ? nil : subnet
        selection = []
        refreshVisibleHosts()
    }

    /// Deletes the saved devices. What a running scan has found is not
    /// saved either. False when they are still on the disk.
    func clearHistory() -> Bool {
        mayRecord = false
        if list.savedScan == nil {
            list.show(nil as ScanChanges?)
        } else if activity.isRunning {
            list.forgetSavedScan()
        } else {
            list.show(nil as SavedScan?)
            activity.reset()
        }
        refreshVisibleHosts()
        return savedScans.clear()
    }

    func stop() {
        activity.stop()
    }

    /// Fills in the last port scan of every device anew.
    func showKnownPorts(_ knownPorts: (DiscoveredHost) -> PortRecord?) {
        if list.setKnownPorts(knownPorts) { refreshVisibleHosts() }
    }

    /// False once the Mac has left the network the devices were found on:
    /// their addresses belong to others then.
    func isOnItsNetwork(_ networks: NetworkSnapshot) -> Bool {
        guard let scannedSubnet, let place else { return false }
        return place.isSameNetwork(as: networks.place(of: scannedSubnet))
    }

    // MARK: - Private

    private func apply(_ batch: [EngineEvent], knownPorts: (DiscoveredHost) -> PortRecord?) {
        var changed = false
        for event in batch {
            if list.apply(event, knownPorts: knownPorts) { changed = true }
        }
        if changed { refreshVisibleHosts() }
    }

    private func refreshVisibleHosts() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching =
            query.isEmpty
            ? Array(list.hosts.values)
            : list.hosts.values.filter { $0.matches(query, isThisMac: isThisMac($0.ip)) }
        visibleHosts = matching.sorted(using: sortOrder)
        matchingNotSeen = list.notSeen.filter { query.isEmpty || $0.matches(query) }.sorted { $0.ip < $1.ip }
    }

    private enum Keys {
        static let subnet = "discovery.subnet"
        static let subnetWasAttached = "discovery.subnetWasAttached"
        static let method = "discovery.method"
        static let identifyDevices = "discovery.identifyDevices"
    }
}

/// The choice in Settings about Discovery.
enum DiscoveryDefaults {
    static let scansAtLaunchKey = "discovery.scansAtLaunch"

    /// On until the user turns it off.
    static var scansAtLaunch: Bool {
        UserDefaults.standard.object(forKey: scansAtLaunchKey) as? Bool ?? true
    }
}

extension EngineEvent {
    fileprivate var isSubnetSummary: Bool {
        if case .subnetFinished = self { true } else { false }
    }
}
