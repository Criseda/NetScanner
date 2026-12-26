import NetScannerKit
import SwiftUI

/// The symbol for a host's kind of device, or for this Mac.
struct DeviceIcon: View {
    let host: DiscoveredHost
    let isThisMac: Bool

    var body: some View {
        Image(systemName: symbolName)
            .foregroundStyle(isKnown ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .help(label)
            .accessibilityLabel(label)
    }

    private var isKnown: Bool { isThisMac || host.kind != nil }

    private var symbolName: String {
        isThisMac ? "laptopcomputer" : host.kind?.symbolName ?? DeviceKind.unknownSymbolName
    }

    private var label: String {
        isThisMac ? String(localized: "This Mac") : host.kind?.label ?? String(localized: "Unknown device")
    }
}
