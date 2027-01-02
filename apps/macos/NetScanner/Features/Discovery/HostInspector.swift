import NetScannerKit
import SwiftUI

/// Details of the selected device, in the window's inspector. Without one,
/// what is known of the network.
struct HostInspector: View {
    let hosts: [DiscoveredHost]
    /// Only worked out when it is shown.
    let networkSummary: () -> NetworkSummary?
    let isThisMac: (IPv4) -> Bool
    let inspector: DeviceInspectorModel
    /// False once the Mac has left the network of the list.
    let isOnItsNetwork: Bool
    let canScanPorts: Bool
    let scanPorts: (DiscoveredHost) -> Void
    let openInPortScan: (IPv4) -> Void

    var body: some View {
        switch hosts.count {
        case 0:
            if let summary = networkSummary() {
                NetworkSummaryView(summary: summary)
            } else {
                ContentUnavailableView(
                    "No Selection", systemImage: "cursorarrow.click",
                    description: Text("Select a device to see its details."))
            }
        case 1:
            HostDetails(
                host: hosts[0], isThisMac: isThisMac(hosts[0].ip), inspector: inspector,
                isOnItsNetwork: isOnItsNetwork, canScanPorts: canScanPorts, scanPorts: scanPorts,
                openInPortScan: openInPortScan)
        default:
            ContentUnavailableView("\(hosts.count) Devices Selected", systemImage: "square.stack.3d.up")
        }
    }
}

private struct HostDetails: View {
    let host: DiscoveredHost
    let isThisMac: Bool
    let inspector: DeviceInspectorModel
    let isOnItsNetwork: Bool
    let canScanPorts: Bool
    let scanPorts: (DiscoveredHost) -> Void
    let openInPortScan: (IPv4) -> Void

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    DeviceIcon(host: host, isThisMac: isThisMac)
                        .font(.system(size: 36))
                        .padding(.bottom, 4)
                    Text(host.hostname ?? host.nameWithoutHostname(isThisMac: isThisMac))
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text(host.ip.description)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }

            Section("Device") {
                row("IP Address", host.ip.description)
                row("Name", host.hostname)
                row("Kind", isThisMac ? String(localized: "This Mac") : host.kind?.label)
                row("Manufacturer", host.vendor)
                row("MAC Address", host.macAddress)
                row("Found Via", host.source.label)
                LabeledContent("Found At") {
                    Text(host.foundAt.momentText())
                }
            }

            OpenPortsSection(
                host: host, inspector: inspector, isOnItsNetwork: isOnItsNetwork, canScan: canScanPorts,
                scan: { scanPorts(host) }, openInPortScan: { openInPortScan(host.ip) })
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value {
            LabeledContent(title) {
                Text(value).textSelection(.enabled)
            }
        }
    }
}

/// The saved result, or the scan that runs or did not get to the end.
private struct OpenPortsSection: View {
    let host: DiscoveredHost
    let inspector: DeviceInspectorModel
    let isOnItsNetwork: Bool
    let canScan: Bool
    let scan: () -> Void
    let openInPortScan: () -> Void

    var body: some View {
        let unsaved = inspector.unsavedScan(of: host)

        Section("Open Ports") {
            if let unsaved {
                DeviceScanStatus(scan: unsaved, activity: inspector.activity)
            } else if host.openPorts == nil {
                Text("Not scanned yet.")
                    .foregroundStyle(.secondary)
            } else if host.openPorts?.isEmpty == true {
                Text("No open ports found.")
                    .foregroundStyle(.secondary)
            }

            ForEach(unsaved?.ports ?? host.openPorts ?? []) { port in
                PortRow(port: port, host: host.ip)
            }

            if unsaved == nil {
                if let ports = host.scannedPorts {
                    LabeledContent("Scanned Ports", value: ports.description)
                }
                if let date = host.portsScannedAt {
                    LabeledContent("Scanned At", value: date.momentText())
                }
            }

            // Why the button below does nothing.
            if !isOnItsNetwork {
                Text("This Mac is not on the network of this device now.")
                    .foregroundStyle(.secondary)
            }

            if inspector.isScanning(host) {
                Button("Stop", systemImage: "stop.fill") { inspector.activity.stop() }
                    .help("Stop the port scan (⌘.)")
            } else if unsaved != nil || host.openPorts != nil {
                Button("Scan Again", systemImage: "arrow.clockwise", action: scan)
                    .disabled(!canScan)
            } else {
                Button("Scan Ports", systemImage: "door.left.hand.open", action: scan)
                    .disabled(!canScan)
            }
            Button("Open in Port Scan", systemImage: "arrow.up.forward.square", action: openInPortScan)
                .help("Choose other ports, and see everything known about each")
        }
    }
}

/// Why a scan of a device finds nothing.
private struct OffNetworkNote: View {
    var body: some View {
        Text("No answer. This Mac is not on the network of this device, which may be out of reach.")
    }
}

/// How far the scan is, or how it ended.
private struct DeviceScanStatus: View {
    let scan: DevicePortScan
    let activity: ScanActivity

    var body: some View {
        switch activity.state {
        case .idle, .running:
            ProgressView(value: scan.progress?.fraction) {
                Text("Scanning…")
            } currentValueLabel: {
                if let progress = scan.progress {
                    // Once a second, so that it also counts down between two
                    // progress events.
                    TimelineView(.periodic(from: activity.tracker.phaseStarted, by: 1)) { _ in
                        Text("\(progress.countText), \(activity.tracker.timeLeftText(at: .now))")
                            .monospacedDigit()
                    }
                }
            }
            .accessibilityAddTraits(.updatesFrequently)
            if scan.isOffNetwork {
                OffNetworkNote()
                    .foregroundStyle(.secondary)
            }

        case .finished:
            VStack(alignment: .leading, spacing: 2) {
                if !scan.isComplete {
                    if let progress = scan.progress {
                        Text("Scan stopped at \(progress.countText)")
                    } else {
                        Text("Scan stopped")
                    }
                }
                if scan.isOffNetwork {
                    OffNetworkNote()
                } else {
                    Text(String.inflected("^[\(scan.ports.count) open port](inflect: true) found"))
                }
            }
            .foregroundStyle(.secondary)

        case .failed(let error):
            VStack(alignment: .leading, spacing: 2) {
                Label("Scan Failed", systemImage: "exclamationmark.triangle")
                Text(error.localizedDescription)
                    .foregroundStyle(.secondary)
                if let reason = error.failureReason {
                    Text(reason)
                        .foregroundStyle(.secondary)
                }
            }
            CopyDiagnosticsButton(source: activity.diagnostics)
        }
    }
}

private struct PortRow: View {
    let port: OpenPort
    let host: IPv4

    var body: some View {
        LabeledContent {
            if port.isWeb, let url = port.webURL(host: host) {
                Link(destination: url) {
                    Image(systemName: "arrow.up.forward.app")
                }
                .help("Open \(url.absoluteString)")
            }
        } label: {
            Label {
                Text(port.service ?? String(localized: "Unknown service"))
                Text(verbatim: "\(port.port)").monospacedDigit()
            } icon: {
                Image(systemName: port.category?.symbolName ?? "questionmark.circle")
            }
        }
    }
}
