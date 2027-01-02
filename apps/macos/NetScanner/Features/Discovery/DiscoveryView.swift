import NetScannerKit
import SwiftUI

/// Find the devices on a subnet (`ns -s`).
struct DiscoveryView: View {
    @Environment(AppModel.self) private var app
    @State private var showsInspector = false
    @SceneStorage("discovery.columns") private var columns = TableColumnCustomization<DiscoveredHost>()

    private var model: DiscoveryModel { app.discovery }

    var body: some View {
        @Bindable var model = model

        HostTable(
            model: model, columns: $columns, isThisMac: app.isThisMac,
            scanPorts: app.scanPorts(of:),
            showDetails: { showsInspector = true }
        )
        .overlay { emptyState }
        .overlay(alignment: .bottom) {
            ScanStatusOverlay(
                activity: model.activity, target: model.scannedSubnet?.description ?? "",
                isWaitingForPermission: app.isWaitingForLocalNetwork)
        }
        .navigationTitle("Discovery")
        .navigationSubtitle(subtitle)
        .searchable(text: $model.searchText, prompt: "Search devices")
        .toolbar { toolbar }
        .inspector(isPresented: $showsInspector) {
            HostInspector(
                hosts: model.selectedHosts, isThisMac: app.isThisMac, scanPorts: app.scanPorts(of:))
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        .confirmationDialog(
            largeScanTitle, isPresented: $model.needsLargeScanConfirmation, titleVisibility: .visible
        ) {
            Button("Scan") { app.startDiscovery(confirmed: true) }
        } message: {
            Text("Large sweeps take longer and send many probes. Make sure you are allowed to scan this network.")
        }
        .csvExporter($model.exportedCSV, defaultFilename: "Devices \(model.scannedSubnet?.description ?? "")")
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
                Button("Copy All Devices") { model.copyRows(of: model.visibleHosts) }
                Button("Export as CSV…", action: model.exportCSV)
            }
            .disabled(model.visibleHosts.isEmpty)
        }

        ToolbarItem {
            Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .help("Show or hide device details")
        }
    }

    // MARK: Status

    private var subtitle: String {
        switch model.activity.state {
        case .idle, .failed:
            return ""
        case .running:
            return .inflected("^[\(model.hostCount) device](inflect: true) found")
        case .finished(let elapsed, let stopped):
            let summary = String.inflected("^[\(model.hostCount) device](inflect: true) in \(elapsed.formattedSeconds)")
            return stopped ? String(localized: "\(summary), stopped") : summary
        }
    }

    private var largeScanTitle: String {
        let count = (try? model.validatedSubnet.get())?.usableHostCount ?? 0
        return String(localized: "Scan \(count.formatted()) addresses?")
    }

    @ViewBuilder
    private var emptyState: some View {
        if case .unavailable(let error) = app.engineStatus {
            EngineUnavailableView(error: error)
        } else if model.visibleHosts.isEmpty, !model.activity.isRunning {
            if app.localNetworkAccess == .denied {
                LocalNetworkDeniedView()
            } else if model.hostCount > 0 {
                ContentUnavailableView.search(text: model.searchText)
            } else {
                DiscoveryEmptyState(
                    state: model.activity.state,
                    subnet: try? model.validatedSubnet.get(),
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
