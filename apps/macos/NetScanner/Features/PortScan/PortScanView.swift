import NetScannerKit
import SwiftUI

/// Find open TCP ports on one host (`ns -p`).
struct PortScanView: View {
    @Environment(AppModel.self) private var app
    /// Read here so that the options follow a change in Settings.
    @AppStorage(PortScanDefaults.timeoutKey) private var defaultTimeout = ""
    @SceneStorage("portScan.columns") private var columns = TableColumnCustomization<OpenPort>()

    private var model: PortScanModel { app.portScan }

    var body: some View {
        @Bindable var model = model

        PortTable(model: model, columns: $columns)
            .overlay { emptyState }
            .overlay(alignment: .bottom) {
                ScanStatusOverlay(
                    activity: model.activity, target: model.scannedHost?.description ?? "",
                    isWaitingForPermission: app.isWaitingForLocalNetwork)
            }
            .navigationTitle("Port Scan")
            .navigationSubtitle(subtitleWithHost)
            .searchable(text: $model.searchText, prompt: "Search ports")
            .toolbar { toolbar }
            .csvExporter($model.exportedCSV, defaultFilename: "Open ports \(model.scannedHost?.description ?? "")")
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        @Bindable var model = model

        ToolbarItem(placement: .principal) {
            PortScanForm(
                hostText: $model.hostText, rangeText: $model.rangeText,
                error: model.validatedOptions.error,
                knownHosts: app.devicesHere.sorted(using: HostComparator(.ip)),
                isThisMac: app.discovery.isThisMac,
                recentHosts: model.recentHosts.excluding(app.devicesHere),
                clearRecentHosts: model.clearRecentHosts,
                submit: app.startScan)
        }

        ToolbarItem(placement: .principal) {
            PortScanOptionsButton(timeoutText: timeoutText)
        }

        ToolbarItem(placement: .primaryAction) {
            ScanToolbarButton(
                isRunning: model.activity.isRunning, canStart: app.canStartScan,
                start: app.startScan, stop: app.stopScan)
        }

        ToolbarItem {
            Menu("Export", systemImage: "square.and.arrow.up") {
                Button("Copy All Ports") {
                    SystemActions.copy(ResultExport.tabSeparated(model.visiblePorts))
                }
                Button("Export as CSV…", action: model.exportCSV)
            }
            .disabled(model.visiblePorts.isEmpty)
        }
    }

    /// The timeout of this form. One that equals the default is not kept,
    /// so that the form follows Settings again.
    private var timeoutText: Binding<String> {
        Binding(
            get: { model.timeoutOverride ?? defaultTimeout },
            set: { model.timeoutOverride = $0 == defaultTimeout ? nil : $0 })
    }

    // MARK: Status

    /// The form can already have another host than the results are of.
    private var subtitleWithHost: String {
        guard let host = model.scannedHost, !subtitle.isEmpty else { return subtitle }
        return "\(host): \(subtitle)"
    }

    private var subtitle: String {
        switch model.activity.state {
        case .idle, .failed:
            return ""
        case .running:
            return .inflected("^[\(model.portCount) open port](inflect: true) found")
        case .finished(let elapsed, let stopped):
            let summary = String.inflected("^[\(model.portCount) open port](inflect: true) in \(elapsed.formattedSeconds)")
            return stopped ? String(localized: "\(summary), stopped") : summary
        }
    }

    private var hasFailed: Bool {
        if case .failed = model.activity.state { true } else { false }
    }

    @ViewBuilder
    private var emptyState: some View {
        if case .unavailable(let error) = app.engineStatus {
            EngineUnavailableView(error: error)
        } else if model.isOffNetwork, !hasFailed, let host = model.scannedHost {
            OffNetworkView(host: host, isRunning: model.activity.isRunning, scan: app.startScan, stop: app.stopScan)
        } else if model.visiblePorts.isEmpty, !model.activity.isRunning {
            if model.portCount > 0 {
                ContentUnavailableView.search(text: model.searchText)
            } else {
                PortScanEmptyState(
                    state: model.activity.state, host: model.scannedHost,
                    diagnostics: model.activity.diagnostics,
                    canScan: app.canStartScan, scan: app.startScan)
            }
        }
    }
}

/// Says why a scan finds nothing: already while it runs, so that nobody
/// has to wait for the end.
private struct OffNetworkView: View {
    let host: IPv4
    let isRunning: Bool
    let scan: () -> Void
    let stop: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(isRunning ? "No Answer So Far" : "No Answer", systemImage: "network.slash")
        } description: {
            Text("\(host.description) has not answered, and this Mac is not on its network. It may be out of reach.")
        } actions: {
            if isRunning {
                Button("Stop", action: stop)
            } else {
                Button("Scan Again", action: scan)
            }
        }
    }
}

/// Host and port range, in the toolbar.
private struct PortScanForm: View {
    @Binding var hostText: String
    @Binding var rangeText: String
    let error: InputError?
    let knownHosts: [DiscoveredHost]
    let isThisMac: (IPv4) -> Bool
    /// Hosts scanned before that are not among `knownHosts`.
    let recentHosts: [IPv4]
    let clearRecentHosts: () -> Void
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                if !knownHosts.isEmpty {
                    Section("Discovered Devices") {
                        ForEach(knownHosts) { host in
                            Button(title(of: host)) { hostText = host.ip.description }
                        }
                    }
                }
                if !recentHosts.isEmpty {
                    Section("Recent") {
                        ForEach(recentHosts, id: \.self) { host in
                            Button(host.description) { hostText = host.description }
                        }
                    }
                    Divider()
                    Button("Clear Recent Hosts", action: clearRecentHosts)
                }
                if knownHosts.isEmpty, recentHosts.isEmpty {
                    Text("Run a discovery scan to list devices here")
                }
            } label: {
                Label("Devices", systemImage: "desktopcomputer")
            }
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .fixedSize()
            .help("Choose a discovered device or a recent host")

            TextField("Host", text: $hostText, prompt: Text(verbatim: "192.168.1.1"))
                .accessibilityLabel("Host")
                .textFieldStyle(.plain)
                .monospacedDigit()
                .frame(width: 110)
                .onSubmit(submit)

            Divider().frame(height: 16)

            TextField("Ports", text: $rangeText, prompt: Text(verbatim: PortScanDefaults.range))
                .accessibilityLabel("Ports")
                .textFieldStyle(.plain)
                .monospacedDigit()
                .frame(width: 80)
                .onSubmit(submit)
                .accessibilityHint("A port or a range, for example 1-1024")

            Menu {
                Button("Well-Known Ports (1-1024)") { rangeText = PortRange.wellKnown.description }
                Button("All Ports (1-65535)") { rangeText = PortRange.all.description }
            } label: {
                Label("Port Presets", systemImage: "chevron.down")
            }
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .fixedSize()
            .help("Common port ranges")

            if let error, !hostText.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .help(error.localizedDescription)
                    .accessibilityLabel(error.localizedDescription)
            }
        }
        .padding(.horizontal, 8)
    }

    /// The address and the name that the device has on Discovery, also
    /// without a hostname.
    private func title(of host: DiscoveredHost) -> String {
        "\(host.ip) — \(host.hostname ?? host.nameWithoutHostname(isThisMac: isThisMac(host.ip)))"
    }
}

/// What the Port Scan screen shows instead of an empty table.
private struct PortScanEmptyState: View {
    let state: ScanActivity.State
    let host: IPv4?
    let diagnostics: Diagnostics
    let canScan: Bool
    let scan: () -> Void

    var body: some View {
        switch state {
        case .idle, .running:
            ContentUnavailableView {
                Label("Scan for Open Ports", systemImage: "door.left.hand.open")
            } description: {
                Text("See which services a device offers. Enter its address, or pick one from Discovery.")
            } actions: {
                Button("Scan", action: scan)
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(!canScan)
            }

        case .finished(_, let stopped):
            ContentUnavailableView {
                Label(stopped ? "Scan Stopped" : "No Open Ports", systemImage: "door.left.hand.closed")
            } description: {
                if let host, !stopped {
                    Text("\(host.description) accepted no connections on these ports.")
                }
            } actions: {
                Button("Scan Again", action: scan)
            }

        case .failed(let error):
            ContentUnavailableView {
                Label("Scan Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
                if let reason = error.failureReason {
                    Text(reason)
                }
            } actions: {
                Button("Try Again", action: scan)
                CopyDiagnosticsButton(source: diagnostics)
            }
        }
    }
}
