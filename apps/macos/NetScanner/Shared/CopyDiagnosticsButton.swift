import NetScannerKit
import SwiftUI

/// Copies what a bug report needs, after saying what is in it: bug
/// reports are public, and the output tells about a private network.
struct CopyDiagnosticsButton: View {
    /// What to copy: that of a screen, or nil for the latest of any.
    var source: Diagnostics?

    @Environment(AppModel.self) private var app
    @State private var isAsking = false

    var body: some View {
        Button("Copy Diagnostics…", systemImage: "doc.on.doc") { isAsking = true }
            .confirmationDialog("Copy diagnostics for a bug report?", isPresented: $isAsking) {
                Button("Copy Without Names and Addresses") { copy(isPrivate: true) }
                    .keyboardShortcut(.defaultAction)
                Button("Copy Everything") { copy(isPrivate: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This copies the versions of the app, its engine and macOS, and the output of the last scan. The output has the names, addresses and MAC addresses of your devices. Bug reports are public, so leave them out unless you are asked for them.")
            }
    }

    private func copy(isPrivate: Bool) {
        let report = (source ?? .latest).report(versions: versions, isPrivate: isPrivate)
        SystemActions.copy(report)
    }

    /// Not localized, like the rest of the report.
    private var versions: String {
        """
        NetScanner for macOS \(Bundle.main.versionDescription)
        Engine: \(engine)
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(Self.architecture)
        """
    }

    private var engine: String {
        switch app.engineStatus {
        case .checking: "not checked yet"
        case .ready(let version): "ns \(version)"
        case .unavailable(let error): error.reportText
        }
    }

    private static var architecture: String {
        #if arch(arm64)
            "Apple silicon"
        #else
            "Intel"
        #endif
    }
}
