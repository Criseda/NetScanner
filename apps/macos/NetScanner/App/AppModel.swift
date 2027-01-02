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
    private(set) var networks: NetworkSnapshot

    var localNetworks: [LocalNetwork] { networks.networks }

    /// For the inspector, while no device is selected.
    var networkSummary: NetworkSummary? { discovery.summary(on: networks) }

    var section: Section = .discovery

    let discovery: DiscoveryModel
    let portScan = PortScanModel()
    let inspector = DeviceInspectorModel()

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

    /// Also run when a discovery scan has ended.
    func refreshLocalNetworks() {
        networks = .read()
        discovery.networksChanged(to: networks)
        portHistory.forgetUnrecognised(placeOf: networks.place(of:))
        showKnownPorts()
        stopLostPortScan()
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
        inspector.historyCleared()
        showKnownPorts()
        stopLostPortScan()
        return isPortHistoryGone && areDevicesGone
    }

    // MARK: Port results

    /// Keeps the result of a finished port scan, and shows it on the
    /// device if it is listed. `start` is from before the scan: the result
    /// is not kept when the Mac changed networks or the history was cleared
    /// meanwhile, or when the address is another device's by now.
    private func record(_ result: PortScanResult, of host: IPv4, start: PortScanStart) {
        guard let place = start.watch.stayed() else { return }
        networks = .read()
        guard
            portHistory.record(
                result, of: host, at: place, macAddress: start.macAddress,
                listed: listedDevice(at: host), clearCount: start.clearCount)
        else { return }
        showKnownPorts()
        // The inspector goes on showing a result that the list does not have.
        if let shown = discovery.host(host), shown.openPorts == nil { return }
        inspector.resultSaved(for: host)
    }

    /// What a port scan has to remember from its start, to tell at its end
    /// whether the result may be kept.
    private struct PortScanStart {
        let watch: PlaceWatch
        /// Of the device that is scanned, as far as known: from macOS, or
        /// else from the list.
        let macAddress: String?
        let clearCount: Int
    }

    private func portScanStart(of ip: IPv4) -> PortScanStart {
        let watch = PlaceWatch(ip)
        return PortScanStart(
            watch: watch, macAddress: watch.start.macAddress ?? listedDevice(at: ip)?.macAddress,
            clearCount: portHistory.clearCount)
    }

    /// Whether the Mac is on the network that the list is from. If not,
    /// another device can have the address of a listed one.
    var isOnListedNetwork: Bool { discovery.isOnItsNetwork(networks) }

    /// The devices to pick a host from on the Port Scan screen.
    var devicesHere: [DiscoveredHost] { isOnListedNetwork ? discovery.visibleHosts : [] }

    private func listedDevice(at ip: IPv4) -> DiscoveredHost? {
        isOnListedNetwork ? discovery.host(ip) : nil
    }

    /// The last port scan of a device of the list, on the network where the
    /// Mac is now.
    private func knownPorts(of host: DiscoveredHost) -> PortRecord? {
        guard isOnListedNetwork else { return nil }
        return portHistory.record(of: host, at: networks.place(of: host.ip))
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

    /// What ⌘. stops: the visible screen's own scan, or else the port scan
    /// in the inspector, but only if it is of the device shown there.
    var stoppableActivity: ScanActivity? {
        if activeActivity.isRunning { return activeActivity }
        let shown = discovery.selectedHosts
        guard section == .discovery, inspector.isShown, shown.count == 1, inspector.isScanning(shown[0])
        else { return nil }
        return inspector.activity
    }

    /// Stops the scan the user can see (⌘.).
    func stopScan() {
        stoppableActivity?.stop()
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
            refreshLocalNetworks()
            let start = portScanStart(of: host)
            portScan.scan(with: engine, confirmed: confirmed) { [weak self] host, result in
                self?.record(result, of: host, start: start)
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

    var canScanDevicePorts: Bool { isEngineUsable && !isWaitingForLocalNetwork && isOnListedNetwork }

    /// `device` as it is listed now, if it still is and can be scanned.
    /// Looks at the networks first: the Mac may have changed them a moment
    /// ago, and the list with them.
    private func deviceToScan(_ device: ListedDevice) -> DiscoveredHost? {
        refreshLocalNetworks()
        guard canScanDevicePorts, let host = discovery.host(device.host.ip),
            device.isSame(as: ListedDevice(host, at: discovery.place))
        else { return nil }
        return host
    }

    /// Scans the ports of a device in the inspector, so the list stays in
    /// view. `confirmed` skips the question asked before a slow scan.
    func scanPorts(of device: ListedDevice, confirmed: Bool = false) {
        guard let host = deviceToScan(device) else { return }
        let ip = host.ip
        discovery.selection = [ip]
        inspector.isShown = true
        guard !inspector.isScanning(host) else { return }

        // Asked before the scan of another device is stopped for this one,
        // as it cannot be resumed.
        let options = PortScanOptions.fromSettings(host: ip)
        if !confirmed, let warning = ScanEstimate.slowPortScanWarning(for: options.ports, timeout: options.timeout) {
            inspector.slowScan = DeviceInspectorModel.SlowScan(device: device, warning: warning)
            return
        }

        afterLocalNetworkCheck(skipIfDenied: false) { [self] in
            // Access may have been granted on another network.
            guard let host = deviceToScan(device) else { return }
            portScan.addRecentHost(ip)
            let start = portScanStart(of: ip)
            inspector.scanPorts(of: host, at: start.watch.start, options: options, with: engine) {
                [weak self] result in
                self?.record(result, of: ip, start: start)
            }
        }
    }

    /// Ends the port scan of a device that the Mac can no longer reach, as
    /// it changed networks, or that the list no longer has, as when a
    /// discovery scan did not find it again: nothing would show that scan,
    /// or could stop it.
    private func stopLostPortScan() {
        inspector.forgetScan(unlessReachedOn: networks)
        // A running scan may still find it.
        if !discovery.activity.isRunning {
            inspector.forgetScan(unlessListed: { discovery.host($0) })
        }
    }

    /// Switches to Port Scan with `host` filled in, to choose other ports.
    func openInPortScan(_ host: IPv4) {
        portScan.fillIn(host)
        section = .portScan
    }
}
