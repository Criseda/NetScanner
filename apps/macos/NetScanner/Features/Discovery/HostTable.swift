import NetScannerKit
import SwiftUI

/// The discovered devices: sortable, searchable, multi-select, with
/// customizable columns.
struct HostTable: View {
    @Bindable var model: DiscoveryModel
    let inspector: DeviceInspectorModel
    @Binding var columns: TableColumnCustomization<DiscoveredHost>
    let isThisMac: (IPv4) -> Bool
    let canScanPorts: Bool
    let scanPorts: (DiscoveredHost) -> Void
    let openInPortScan: (IPv4) -> Void
    let showDetails: () -> Void

    var body: some View {
        Table(
            model.visibleHosts, selection: $model.selection, sortOrder: $model.sortOrder,
            columnCustomization: $columns
        ) {
            TableColumn("Name", sortUsing: HostComparator(.name)) { host in
                HStack(spacing: 6) {
                    // As wide as the widest symbol, so the names line up.
                    DeviceIcon(host: host, isThisMac: isThisMac(host.ip))
                        .frame(width: 22)
                    if let hostname = host.hostname {
                        Text(hostname)
                    } else {
                        // Secondary, so it does not pass for a real name.
                        Text(host.nameWithoutHostname(isThisMac: isThisMac(host.ip)))
                            .foregroundStyle(.secondary)
                    }
                    if host.isNew { NewDeviceBadge() }
                }
            }
            .width(min: 120, ideal: 180)
            .customizationID("name")

            TableColumn("IP Address", sortUsing: HostComparator(.ip)) { host in
                Text(host.ip.description).monospacedDigit()
            }
            .width(min: 100, ideal: 120)
            .customizationID("ip")

            TableColumn("Manufacturer", sortUsing: HostComparator(.vendor)) { host in
                OptionalText(host.vendor)
            }
            .width(min: 120, ideal: 200)
            .customizationID("vendor")

            TableColumn("MAC Address", sortUsing: HostComparator(.macAddress)) { host in
                OptionalText(host.macAddress).monospaced()
            }
            .width(min: 120, ideal: 140)
            .customizationID("mac")

            TableColumn("Found Via", sortUsing: HostComparator(.source)) { host in
                Text(host.source.label).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 70)
            .customizationID("source")

            TableColumn("Open Ports", sortUsing: HostComparator(.openPorts)) { host in
                OpenPortsCell(host: host, inspector: inspector)
            }
            .width(min: 100, ideal: 180)
            .customizationID("ports")
        }
        .tableColumnHeaders(model.showsColumnHeaders ? .automatic : .hidden)
        // Stripes behind an empty-state message read as clutter.
        .alternatingRowBackgrounds(model.visibleHosts.isEmpty ? .disabled : .enabled)
        .contextMenu(forSelectionType: IPv4.self) { selection in
            menu(for: selection)
        } primaryAction: { _ in
            showDetails()
        }
        .onCopyCommand {
            [NSItemProvider(object: model.rowsText(of: model.selectedHosts) as NSString)]
        }
    }

    @ViewBuilder
    private func menu(for selection: Set<IPv4>) -> some View {
        let hosts = model.visibleHosts.filter { selection.contains($0.ip) }
        if let host = hosts.first, hosts.count == 1 {
            Button("Scan Ports", systemImage: "door.left.hand.open") { scanPorts(host) }
                .disabled(!canScanPorts)
            Button("Open in Port Scan", systemImage: "arrow.up.forward.square") { openInPortScan(host.ip) }
            Button("Show Details", systemImage: "info.circle", action: showDetails)
            OpenInBrowserItem(host: host)
            Divider()
            Button("Copy IP Address") { SystemActions.copy(host.ip.description) }
            if let hostname = host.hostname {
                Button("Copy Name") { SystemActions.copy(hostname) }
            }
            if let mac = host.macAddress {
                Button("Copy MAC Address") { SystemActions.copy(mac) }
            }
        }
        if !hosts.isEmpty {
            Button(hosts.count == 1 ? "Copy Row" : "Copy \(hosts.count) Rows") {
                SystemActions.copy(model.rowsText(of: hosts))
            }
        }
    }
}

/// "Open in Browser" for one device: every open web port with its address,
/// or a single item while there may be a page that no port scan looked for.
struct OpenInBrowserItem: View {
    let host: DiscoveredHost

    var body: some View {
        let pages = host.webPages
        if let page = host.possibleWebPage {
            Button("Open in Browser", systemImage: "safari") { SystemActions.open(page) }
        } else if !pages.isEmpty {
            Menu("Open in Browser", systemImage: "safari") {
                ForEach(pages, id: \.self) { page in
                    Button(page.absoluteString) { SystemActions.open(page) }
                }
            }
        }
    }
}

/// The saved open ports, or that the device is being scanned. A view of
/// its own, so that a scan updates these cells and not the whole table.
private struct OpenPortsCell: View {
    let host: DiscoveredHost
    let inspector: DeviceInspectorModel

    var body: some View {
        if inspector.isScanning(host) {
            Text("Scanning…").foregroundStyle(.secondary)
        } else {
            OptionalText(host.openPorts?.summary())
                .help(portsHelp)
        }
    }

    /// Every open port, and which ports were scanned and when.
    private var portsHelp: String {
        let ports = host.openPorts?.map(\.shortText).joined(separator: ", ") ?? ""
        return [ports, host.portScanNote() ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// On a device that showed up on its network within the last day.
struct NewDeviceBadge: View {
    var body: some View {
        Text("New")
            .font(.caption)
            .padding(.horizontal, 6)
            .background(TintShapeStyle().opacity(0.2), in: .capsule)
            .help("Not on this network in earlier scans")
    }
}

/// A table cell that shows a dash for a missing value.
struct OptionalText: View {
    let value: String?

    init(_ value: String?) {
        self.value = value
    }

    var body: some View {
        if let value {
            Text(value)
        } else {
            Text(verbatim: "—")
                .foregroundStyle(.tertiary)
                .accessibilityLabel("None")
        }
    }

    func monospaced() -> some View {
        fontDesign(.monospaced)
    }
}
