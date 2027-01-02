import NetScannerKit
import SwiftUI

/// Details of the selected device, in the window's inspector.
struct HostInspector: View {
    let hosts: [DiscoveredHost]
    let isThisMac: (IPv4) -> Bool
    let scanPorts: (IPv4) -> Void

    var body: some View {
        switch hosts.count {
        case 0:
            ContentUnavailableView(
                "No Selection", systemImage: "cursorarrow.click",
                description: Text("Select a device to see its details."))
        case 1:
            HostDetails(host: hosts[0], isThisMac: isThisMac(hosts[0].ip), scanPorts: scanPorts)
        default:
            ContentUnavailableView("\(hosts.count) Devices Selected", systemImage: "square.stack.3d.up")
        }
    }
}

private struct HostDetails: View {
    let host: DiscoveredHost
    let isThisMac: Bool
    let scanPorts: (IPv4) -> Void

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

            Section("Open Ports") {
                if let ports = host.openPorts {
                    if ports.isEmpty {
                        Text("No open ports found.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(ports) { port in
                        PortRow(port: port, host: host.ip)
                    }
                    row("Scanned Ports", host.scannedPorts?.description)
                    row("Scanned At", host.portsScannedAt?.momentText())
                    Button("Scan Again", systemImage: "arrow.clockwise") { scanPorts(host.ip) }
                } else {
                    Text("Not scanned yet.")
                        .foregroundStyle(.secondary)
                    Button("Scan Ports", systemImage: "door.left.hand.open") { scanPorts(host.ip) }
                }
            }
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
