import SwiftUI

/// Show or hide the inspector, in the View menu. SwiftUI's own
/// `InspectorCommands` uses ⌃⌘I; Apple's apps use ⌥⌘I.
struct InspectorMenuCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button(model.inspector.isShown ? "Hide Inspector" : "Show Inspector") {
                model.inspector.isShown.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(model.section != .discovery)
        }
    }
}
