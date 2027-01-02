import NetScannerKit
import SwiftUI

/// Find the devices on a subnet (`ns -s`).
struct DiscoveryView: View {
    @Environment(AppModel.self) private var app
    @SceneStorage("discovery.columns") private var columns = TableColumnCustomization<DiscoveredHost>()

    private var model: DiscoveryModel { app.discovery }

    var body: some View {
        @Bindable var model = model
        @Bindable var inspector = app.inspector

        devices
            .navigationTitle("Discovery")
            .navigationSubtitle(subtitle)
            .searchable(text: $model.searchText, prompt: "Search devices")
            .toolbar { toolbar }
            .inspector(isPresented: $inspector.isShown) {
                HostInspector(
                    hosts: model.selectedHosts, networkSummary: { app.networkSummary },
                    isThisMac: model.isThisMac, inspector: inspector, isOnItsNetwork: app.isOnListedNetwork,
                    canScanPorts: app.canScanDevicePorts, scanPorts: scanPorts,
                    openInPortScan: app.openInPortScan)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
            }
            .confirmationDialog(
                largeScanTitle, isPresented: $model.needsLargeScanConfirmation, titleVisibility: .visible
            ) {
                Button("Scan") { app.startDiscovery(confirmed: true) }
            } message: {
                Text("Large sweeps take longer and send many probes. Make sure you are allowed to scan this network.")
            }
            .confirmationDialog(
                slowScanTitle, isPresented: asksAboutSlowScan, titleVisibility: .visible,
                presenting: app.inspector.slowScan
            ) { scan in
                Button("Scan") { app.scanPorts(of: scan.device, confirmed: true) }
            } message: { scan in
                Text(scan.warning)
            }
            .csvExporter($model.exportedCSV, defaultFilename: "Devices \(model.scannedSubnet?.description ?? "")")
    }

    /// The table, with what is said above, below and in place of it.
    private var devices: some View {
        HostTable(
            model: model, inspector: app.inspector, columns: $columns, isThisMac: model.isThisMac,
            canScanPorts: app.canScanDevicePorts, scanPorts: scanPorts,
            openInPortScan: app.openInPortScan, showDetails: { app.inspector.isShown = true }
        )
        .overlay { emptyState }
        .overlay(alignment: .bottom) {
            ScanStatusOverlay(
                activity: model.activity, target: model.scannedSubnet?.description ?? "",
                isWaitingForPermission: app.isWaitingForLocalNetwork)
        }
        .safeAreaInset(edge: .top, spacing: 0) { banner }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.visibleNotSeen.isEmpty {
                NotSeenDevices(devices: model.visibleNotSeen)
            }
        }
    }

    /// With where the list is from now, for a menu that stays open while
    /// the list changes.
    private var scanPorts: (DiscoveredHost) -> Void {
        let place = model.place
        return { app.scanPorts(of: ListedDevice($0, at: place)) }
    }

    private var slowScanTitle: String {
        String(localized: "Start a slow scan of \(app.inspector.slowScan?.device.host.ip.description ?? "")?")
    }

    private var asksAboutSlowScan: Binding<Bool> {
        Binding(
            get: { app.inspector.slowScan != nil }, set: { if !$0 { app.inspector.slowScan = nil } })
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        @Bindable var model = model

        ToolbarItem(placement: .principal) {
            SubnetField(
                text: $model.subnetText, error: model.validatedSubnet.error,
                networks: app.localNetworks, refreshNetworks: app.refreshLocalNetworks,
                submit: app.startScan)
        }

        ToolbarItem(placement: .principal) {
            Menu("Options", systemImage: "slider.horizontal.3") {
                DiscoveryOptionItems(model: model)
            }
            .help("Discovery method and device identification")
        }

        ToolbarItem(placement: .primaryAction) {
            ScanToolbarButton(
                isRunning: model.activity.isRunning, canStart: app.canStartScan,
                start: app.startScan, stop: app.stopScan)
        }

        ToolbarItem {
            Menu("Export", systemImage: "square.and.arrow.up") {
                Button("Copy All Devices", action: model.copyAll)
                Button("Export as CSV…", action: model.exportCSV)
            }
            .disabled(!model.hasVisibleDevices)
        }

        ToolbarItem {
            Button("Inspector", systemImage: "sidebar.trailing") { app.inspector.isShown.toggle() }
                .help("Show or hide device details (⌥⌘I)")
        }
    }

    // MARK: Status

    private var subtitle: String {
        if let saved = model.savedScan, !model.activity.isRunning { return subtitle(of: saved) }
        switch model.activity.state {
        case .idle, .failed:
            return ""
        case .running:
            return .inflected("^[\(model.foundCount) device](inflect: true) found")
        case .finished(let elapsed, let stopped):
            let summary = String.inflected("^[\(model.hostCount) device](inflect: true) in \(elapsed.formattedSeconds)")
            if stopped { return String(localized: "\(summary), stopped") }
            return model.newCount > 0 ? String(localized: "\(summary), \(model.newCount) new") : summary
        }
    }

    /// Says that the list is from an earlier scan, and why it still is if
    /// there was a new one. A date, as an age would have to be kept current.
    private func subtitle(of saved: SavedScan) -> String {
        let date = saved.scannedAt.formatted(date: .abbreviated, time: .shortened)
        let summary = String.inflected("^[\(model.hostCount) device](inflect: true) scanned on \(date)")
        return switch model.activity.state {
        case .idle, .running: summary
        case .finished(elapsed: _, stopped: true): String(localized: "\(summary), new scan stopped")
        case .finished: String(localized: "\(summary), network changed during the new scan")
        case .failed: String(localized: "\(summary), new scan failed")
        }
    }

    private var largeScanTitle: String {
        let count = (try? model.validatedSubnet.get())?.usableHostCount ?? 0
        return String(localized: "Scan \(count.formatted()) addresses?")
    }

    /// Saved devices can be listed while nothing can be scanned. Then the
    /// reason is above them: without it, Scan would do nothing and say
    /// nothing.
    @ViewBuilder
    private var banner: some View {
        if !model.visibleHosts.isEmpty {
            if case .unavailable(let error) = app.engineStatus {
                DiscoveryBanner(
                    title: "Scan Engine Unavailable",
                    message: [error.localizedDescription, error.failureReason].compactMap(\.self).joined(separator: " "),
                    symbolName: "exclamationmark.octagon"
                ) {
                    CopyDiagnosticsButton()
                }
            } else if app.localNetworkAccess == .denied {
                DiscoveryBanner(
                    title: "Local Network Access Needed",
                    message: String(
                        localized: "NetScanner needs permission to look for these devices again. Turn on NetScanner in Privacy & Security ▸ Local Network, then come back."),
                    symbolName: "lock.shield"
                ) {
                    Button("Open Privacy Settings", action: SystemActions.openLocalNetworkSettings)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.visibleHosts.isEmpty, !model.activity.isRunning {
            if case .unavailable(let error) = app.engineStatus {
                EngineUnavailableView(error: error)
            } else if app.localNetworkAccess == .denied {
                LocalNetworkDeniedView()
            } else if model.hostCount > 0 {
                ContentUnavailableView.search(text: model.searchText)
            } else {
                DiscoveryEmptyState(
                    state: model.activity.state,
                    subnet: try? model.validatedSubnet.get(),
                    diagnostics: model.activity.diagnostics,
                    scan: app.startScan)
            }
        }
    }
}

/// How to discover devices, for the toolbar's Options and the Scan menu.
struct DiscoveryOptionItems: View {
    @Bindable var model: DiscoveryModel

    var body: some View {
        Picker("Discovery Method", selection: $model.method) {
            Text("TCP, Multicast and ARP").tag(DiscoveryOptions.Method.standard)
            Text("ICMP Ping").tag(DiscoveryOptions.Method.ping)
        }
        .pickerStyle(.inline)
        Toggle("Identify Devices", isOn: $model.identifyDevices)
    }
}

extension Result {
    var error: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}

extension Duration {
    /// "1.4 s"
    var formattedSeconds: String {
        formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 1)))
    }
}
