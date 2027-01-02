import SwiftUI

@main
struct NetScannerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        // One window: the app is a single tool, and a second window
        // would only race the first for the same network.
        Window("NetScanner", id: "main") {
            ContentView()
                .environment(model)
                .task {
                    await model.checkEngine()
                    await model.scanAtLaunch()
                }
                .task { await model.followNetworkChanges() }
                // The sweep may have been the first to reach the router,
                // and the Mac can have changed networks during the scan.
                .onChange(of: model.discovery.activity.isRunning) { _, isRunning in
                    if !isRunning { model.refreshLocalNetworks() }
                }
                .onAppear(perform: model.checkLocalNetworkAccess)
                .onReceive(
                    NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
                ) { _ in model.checkLocalNetworkAccess() }
        }
        .defaultSize(width: 1_100, height: 680)
        .commands {
            ResultCommands(model: model)
            ScanCommands(model: model)
            InspectorMenuCommands(model: model)
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
