import Foundation
import NetScannerKit

/// App-wide state: the engine, the attached networks, and the two scan
/// screens, plus the hand-offs between them.
@Observable
final class AppModel {
    enum Section: String, CaseIterable, Identifiable {
        case discovery, portScan

        var id: Self { self }

        var title: LocalizedStringResource {
            switch self {
            case .discovery: "Discovery"
            case .portScan: "Port Scan"
            }
        }

        var symbolName: String {
            switch self {
            case .discovery: "network"
            case .portScan: "door.left.hand.open"
            }
        }
    }

    enum EngineStatus: Equatable {
        case checking
        case ready(version: String)
        case unavailable(EngineError)
    }

    let engine: ScanEngine
    private(set) var engineStatus: EngineStatus = .checking

    /// The networks this Mac is on, as last looked at.
    private(set) var networks: NetworkSnapshot {
        didSet { discovery.ownAddresses = ownAddresses }
    }

    var localNetworks: [LocalNetwork] { networks.networks }

    private var ownAddresses: Set<IPv4> { Set(localNetworks.map(\.address)) }

    var section: Section = .discovery

    let discovery: DiscoveryModel
    let portScan = PortScanModel()

    /// Local Network access, from the check at launch; nil until macOS
    /// (or the user, at the prompt) has answered.
    private(set) var localNetworkAccess: LocalNetworkAccess?
    private var localNetworkCheck: Task<LocalNetworkAccess, Never>?

    /// The window can open again while the app runs.
    private var hasOpened = false

    /// A scan was requested while the Local Network check is still
    /// waiting for the user; it starts once they answer.
    private(set) var isWaitingForLocalNetwork = false

    /// Open ports of earlier port scans, by network and host.
    private var portHistory = PortHistory(folder: .savedResults)

    init(engine: ScanEngine = .bundled) {
        self.engine = engine
        let networks = NetworkSnapshot.read()
        self.networks = networks
        let savedScans = SavedScans(folder: .savedResults)
        savedScans.forgetOld()
        discovery = DiscoveryModel(networks: networks, savedScans: savedScans)
        discovery.ownAddresses = ownAddresses
        showKnownPorts()
    }

    /// Checks that the bundled engine runs, once at launch.
    func checkEngine() async {
        do {
            engineStatus = .ready(version: try await engine.version())
        } catch let error as EngineError {
            engineStatus = .unavailable(error)
        } catch {
            engineStatus = .unavailable(.launchFailed(reason: error.localizedDescription))
        }
    }

    /// Asks for Local Network access before any scan does, so the
    /// system prompt appears at launch rather than silently swallowing
    /// the first scan. Run again whenever access is not yet granted and
    /// the app becomes active: the user may have changed it in System
    /// Settings meanwhile.
    func checkLocalNetworkAccess() {
        guard localNetworkCheck == nil, localNetworkAccess != .granted else { return }
        let check = Task { await LocalNetworkPermission.check() }
        localNetworkCheck = check
        Task {
            localNetworkAccess = await check.value
            localNetworkCheck = nil
        }
    }

    /// Whether `ip` is one of this Mac's own addresses.
    func isThisMac(_ ip: IPv4) -> Bool {
        localNetworks.contains { $0.address == ip }
    }

    func refreshLocalNetworks() {
        networks = .read()
        discovery.networksChanged(to: networks)
        portHistory.forgetUnrecognised(placeOf: networks.place(of:))
        showKnownPorts()
    }

    /// Keeps the networks current while the app is open. Joining one
    /// raises several events, the first before the default route is there,
    /// so each is given a second to settle.
    func followNetworkChanges() async {
        var laterLooks: Task<Void, Never>?
        defer { laterLooks?.cancel() }
        for await _ in NetworkSnapshot.changes() {
            laterLooks?.cancel()
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            refreshLocalNetworks()
            laterLooks = Task { [weak self] in await self?.lookAgainUntilRecognised() }
        }
    }

    /// The router's MAC address can take a moment longer, as somebody has
    /// to talk to the router first, and no event tells when it is there.
    /// Some networks have no router, so not forever.
    private func lookAgainUntilRecognised() async {
        for wait in [2, 5, 15] where !networks.isRecognised {
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            refreshLocalNetworks()
        }
    }

    /// Deletes everything saved from earlier scans. False when some of it
    /// is still on the disk.
    func clearHistory() -> Bool {
        let isPortHistoryGone = portHistory.clear()
        let areDevicesGone = discovery.clearHistory()
        portScan.clearRecentHosts()
        showKnownPorts()
        return isPortHistoryGone && areDevicesGone
    }

    // MARK: Port results

    /// Keeps the result of a finished port scan, and shows it on the
    /// device if it is listed. `watch` is from the start of the scan: the
    /// result is not kept when the Mac changed networks meanwhile.
    func record(_ result: PortScanResult, of host: IPv4, watch: PlaceWatch) {
        guard let place = watch.stayed() else { return }
        portHistory.record(result, of: host, at: place)
        networks = .read()
        showKnownPorts()
    }

    /// The last port scan of a device of the list, on the network where the
    /// Mac is now.
    private func knownPorts(of host: DiscoveredHost) -> PortRecord? {
        guard discovery.isOnItsNetwork(networks) else { return nil }
        let place = networks.place(of: host.ip)
        guard let record = portHistory.record(of: host.ip, at: place),
            !HostPlace.areDifferent(record.place.macAddress, host.macAddress)
        else { return nil }
        return record
    }

    private func showKnownPorts() {
        discovery.showKnownPorts(knownPorts(of:))
    }

    // MARK: Scans

    var isEngineUsable: Bool {
        if case .unavailable = engineStatus { false } else { true }
    }

    var activeActivity: ScanActivity {
        switch section {
        case .discovery: discovery.activity
        case .portScan: portScan.activity
        }
    }

    var canStartScan: Bool {
        guard isEngineUsable, !activeActivity.isRunning, !isWaitingForLocalNetwork else {
            return false
        }
        switch section {
        case .discovery: return (try? discovery.validatedSubnet.get()) != nil
        case .portScan: return (try? portScan.validatedOptions.get()) != nil
        }
    }

    /// Starts a scan on the visible screen (⌘R).
    func startScan() {
        guard canStartScan else { return }
        switch section {
        case .discovery: startDiscovery()
        case .portScan: startPortScan()
        }
    }

    /// Stops the scan on the visible screen (⌘.).
    func stopScan() {
        activeActivity.stop()
    }

    /// `confirmed` skips the question asked before very large sweeps.
    /// Discovery is pointless without Local Network access, so it does
    /// not start when access is denied; the screen explains why.
    func startDiscovery(confirmed: Bool = false) {
        afterLocalNetworkCheck(skipIfDenied: true) { [self] in
            // The Mac may have changed networks since the last look, and
            // its old address may now be another device's.
            refreshLocalNetworks()
            discovery.scan(with: engine, on: networks, confirmed: confirmed) { [weak self] host in
                self?.knownPorts(of: host)
            }
        }
    }

    /// Scans a network that is known from before, once, when the app opens.
    /// Joining one later does not start a scan.
    func scanAtLaunch() async {
        guard !hasOpened else { return }
        hasOpened = true
        // Only with a clear yes: without access the scan would find this
        // Mac alone, and that would take the place of the saved devices.
        let access = await localNetworkCheck?.value ?? localNetworkAccess
        guard access == .granted, case .ready = engineStatus else { return }
        // The Mac can have moved since the list was shown.
        refreshLocalNetworks()
        discovery.rescanAtLaunch(with: engine, on: networks) { [weak self] host in
            self?.knownPorts(of: host)
        }
    }

    /// Port scans run even without Local Network access: the host may be
    /// beyond the local network. `confirmed` skips the question asked
    /// before a scan that a long timeout makes slow.
    func startPortScan(confirmed: Bool = false) {
        afterLocalNetworkCheck(skipIfDenied: false) { [self] in
            guard let host = try? portScan.validatedOptions.get().host else { return }
            let watch = PlaceWatch(host)
            portScan.scan(with: engine, confirmed: confirmed) { [weak self] host, result in
                self?.record(result, of: host, watch: watch)
            }
        }
    }

    /// Runs `scan` now, or once the pending Local Network check answers.
    private func afterLocalNetworkCheck(skipIfDenied: Bool, _ scan: @escaping () -> Void) {
        guard let check = localNetworkCheck else {
            if !(skipIfDenied && localNetworkAccess == .denied) { scan() }
            return
        }
        isWaitingForLocalNetwork = true
        Task {
            let access = await check.value
            isWaitingForLocalNetwork = false
            if !(skipIfDenied && access == .denied) { scan() }
        }
    }

    /// Switches to Port Scan and scans `host` with the default ports.
    func scanPorts(of host: IPv4) {
        section = .portScan
        portScan.hostText = host.description
        startPortScan()
    }
}
