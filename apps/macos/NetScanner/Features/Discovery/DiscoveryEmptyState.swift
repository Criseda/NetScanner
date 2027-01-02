import NetScannerKit
import SwiftUI

/// What the Discovery screen shows instead of an empty table.
struct DiscoveryEmptyState: View {
    let state: ScanActivity.State
    let subnet: Subnet?
    let diagnostics: Diagnostics
    let scan: () -> Void

    var body: some View {
        switch state {
        case .idle, .running:
            ContentUnavailableView {
                Label("Discover Devices", systemImage: "network")
            } description: {
                Text("Find every device on your network: computers, phones, printers, TVs and smart home gear.")
            } actions: {
                if let subnet {
                    Button("Scan \(subnet.description)", action: scan)
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                }
            }

        case .finished(_, let stopped):
            ContentUnavailableView {
                Label(stopped ? "Scan Stopped" : "No Devices Found", systemImage: "wifi.exclamationmark")
            } description: {
                if stopped {
                    Text("It stopped before any device was found.")
                } else {
                    Text("Nothing answered on this subnet. Check the subnet, or try the ICMP Ping method in Options.")
                    Text("NetScanner also needs Local Network access, which you can turn on in Privacy & Security.")
                }
            } actions: {
                if !stopped {
                    Button("Open Privacy Settings", action: SystemActions.openLocalNetworkSettings)
                }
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

/// Shown on every screen when the bundled engine cannot run.
struct EngineUnavailableView: View {
    let error: EngineError

    var body: some View {
        ContentUnavailableView {
            Label("Scan Engine Unavailable", systemImage: "exclamationmark.octagon")
        } description: {
            Text(error.localizedDescription)
            if let reason = error.failureReason {
                Text(reason)
            }
        } actions: {
            CopyDiagnosticsButton()
        }
    }
}

/// Shown instead of Discovery when the user declined Local Network
/// access: without it, a scan can only ever find this Mac.
struct LocalNetworkDeniedView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Local Network Access Needed", systemImage: "lock.shield")
        } description: {
            Text("NetScanner needs permission to find devices on your network. Turn on NetScanner in Privacy & Security ▸ Local Network, then come back.")
        } actions: {
            Button("Open Privacy Settings", action: SystemActions.openLocalNetworkSettings)
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
    }
}
