import NetScannerKit
import SwiftUI

/// What kind of device it is, as a symbol, or for this Mac.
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
        host.kindLabel(isThisMac: isThisMac)
    }
}
