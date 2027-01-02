import NetScannerKit
import SwiftUI

/// The Scan menu, so every scan action has a menu item.
struct ScanCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Scan") {
            Button("Start Scan", systemImage: "play.fill") { model.startScan() }
                .keyboardShortcut("r")
                .disabled(!model.canStartScan)

            Button("Stop Scan", systemImage: "stop.fill") { model.stopScan() }
                .keyboardShortcut(".")
                .disabled(model.stoppableActivity == nil)

            Divider()

            DeviceItems(model: model)

            Divider()

            DiscoveryOptionItems(model: model.discovery)
                .disabled(model.section != .discovery)

            Divider()

            ForEach(Array(AppModel.Section.allCases.enumerated()), id: \.element) { index, section in
                Button(String(localized: section.title), systemImage: section.symbolName) {
                    model.section = section
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
        }
    }
}

/// What can be done with the selected device, or with the web ports
/// selected on Port Scan.
private struct DeviceItems: View {
    let model: AppModel

    var body: some View {
        let device = model.selectedDevice
        let place = model.discovery.place

        Button("Scan Ports of Selected Device", systemImage: "door.left.hand.open") {
            if let device { model.scanPorts(of: ListedDevice(device, at: place)) }
        }
        .disabled(device == nil || !model.canScanDevicePorts)

        if let device, device.hasBrowserEntry {
            OpenInBrowserItem(host: device)
        } else {
            let pages = model.selectedPortPages
            Button("Open in Browser", systemImage: "safari") {
                for page in pages { SystemActions.open(page) }
            }
            .disabled(pages.isEmpty)
        }
    }
}
