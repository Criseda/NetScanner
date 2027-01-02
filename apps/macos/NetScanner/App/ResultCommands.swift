import SwiftUI

/// What can be done with results, in the File and Edit menus where
/// Mac users look for it. Toolbars and row menus have the same actions.
///
/// Items that do not apply stay in place, disabled.
struct ResultCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .importExport) {
            Button("Export as CSV…", systemImage: "square.and.arrow.up") { model.exportResults() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!model.hasVisibleResults)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            CopyItems(model: model)
        }
    }
}

private struct CopyItems: View {
    let model: AppModel

    var body: some View {
        let addresses = model.selectedAddresses
        let device = model.selectedDevice

        Button("Copy All Results") { model.copyAllResults() }
            .disabled(!model.hasVisibleResults)
        Button("Copy Address") { SystemActions.copy(addresses.joined(separator: "\n")) }
            .disabled(addresses.isEmpty)
        Button("Copy Name") { copy(device?.hostname) }
            .disabled(device?.hostname == nil)
        Button("Copy MAC Address") { copy(device?.macAddress) }
            .disabled(device?.macAddress == nil)
    }

    private func copy(_ text: String?) {
        if let text { SystemActions.copy(text) }
    }
}
