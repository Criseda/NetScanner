import NetScannerKit
import SwiftUI

/// The devices that earlier scans of this network found and the last one
/// did not, below the results. Apart from them, as one of these can have
/// had the address that another device has now.
struct NotSeenDevices: View {
    let devices: [DiscoveredHost]
    @State private var isExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            DisclosureGroup(isExpanded: $isExpanded) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(devices.enumerated()), id: \.offset) { _, device in
                            NotSeenRow(device: device)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 180)
            } label: {
                Text(String.inflected("^[\(devices.count) device](inflect: true) not seen in this scan"))
                    .help("They may be off or away. A quiet device can also miss a scan.")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }
}

private struct NotSeenRow: View {
    let device: DiscoveredHost

    var body: some View {
        HStack(spacing: 8) {
            DeviceIcon(host: device, isThisMac: false)
                .frame(width: 22)
            if let hostname = device.hostname {
                Text(hostname)
            } else {
                // Secondary, as in the table.
                Text(device.nameWithoutHostname()).foregroundStyle(.secondary)
            }
            Text(device.ip.description)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if let macAddress = device.macAddress {
                Text(macAddress)
                    .monospaced()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("Last seen \(device.foundAt.formatted(date: .abbreviated, time: .shortened))")
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}
