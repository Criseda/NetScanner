import NetScannerKit
import SwiftUI

/// The Settings window (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("About", systemImage: "info.circle") {
                AboutSettings()
            }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @AppStorage(PortScanDefaults.timeoutKey) private var timeout = ""

    var body: some View {
        Form {
            Section {
                DefaultPortsSetting()
                ValidatedField(
                    "Timeout per port", text: $timeout, prompt: String(localized: "Automatic"),
                    validate: { (text) throws(InputError) in try ProbeTimeout.parse(text) })
            } header: {
                Text("Port Scan")
            } footer: {
                Text("Leave the timeout empty to let NetScanner learn the right wait from each host’s answers (100–500 ms). Set one in milliseconds only for links slower than that.")
                    .foregroundStyle(.secondary)
            }
            DiscoverySettings()
            HistorySettings()
            UpdatesSection()
        }
        .formStyle(.grouped)
    }
}

/// The ranges that the Port Scan screen offers, or one of the user's own.
private struct DefaultPortsSetting: View {
    @AppStorage(PortScanDefaults.rangeKey) private var range = PortScanDefaults.range
    /// The field for a custom range shows, whatever is in it.
    @State private var isCustom = false

    var body: some View {
        Picker("Ports to scan", selection: choice) {
            Text("Well-Known Ports (1-1024)").tag(PortRange?.some(.wellKnown))
            Text("All Ports (1-65535)").tag(PortRange?.some(.all))
            Text("Custom Range").tag(PortRange?.none)
        }
        if choice.wrappedValue == nil {
            ValidatedField(
                "Custom range", text: $range, prompt: PortScanDefaults.range,
                validate: { (text) throws(InputError) in try PortRange(validating: text) })
                // Or it would go away while typing, at the "1-1024" of "1-10240".
                .onAppear { isCustom = true }
        }
    }

    /// Nil for a custom range.
    private var choice: Binding<PortRange?> {
        Binding {
            let saved = try? PortRange(validating: range)
            return !isCustom && (saved == .wellKnown || saved == .all) ? saved : nil
        } set: { chosen in
            isCustom = chosen == nil
            if let chosen { range = chosen.description }
        }
    }
}

private struct DiscoverySettings: View {
    @AppStorage(DiscoveryDefaults.scansAtLaunchKey) private var scansAtLaunch = true

    var body: some View {
        Section {
            Toggle("Scan When the App Opens", isOn: $scansAtLaunch)
        } header: {
            Text("Discovery")
        } footer: {
            Text("Only on a network you have scanned before. Its saved devices stay on screen until the scan is done.")
                .foregroundStyle(.secondary)
        }
    }
}

/// What the app saved from earlier scans, and the way to delete it.
private struct HistorySettings: View {
    @Environment(AppModel.self) private var app
    @State private var isConfirming = false
    @State private var status: LocalizedStringKey?

    var body: some View {
        Section {
            LabeledContent("Saved devices, ports and recent hosts") {
                HStack {
                    if let status {
                        Text(status).foregroundStyle(.secondary)
                    }
                    Button("Clear History…") { isConfirming = true }
                }
            }
            .confirmationDialog("Clear all saved devices, port results and recent hosts?", isPresented: $isConfirming) {
                Button("Clear History", role: .destructive) {
                    status = app.clearHistory() ? "Cleared." : "Could not delete the saved file."
                }
            }
        } header: {
            Text("History")
        } footer: {
            Text("NetScanner keeps the devices of each network and their open ports on this Mac for 90 days, and shows them only on that network.")
                .foregroundStyle(.secondary)
        }
    }
}

/// Where new versions are listed. The app contacts nothing by itself, so
/// it cannot tell whether there is one.
private struct UpdatesSection: View {
    /// This app's releases. The repository's releases page also has those
    /// of the engine and the Windows app, hence the search.
    private static let releasesPage = URL(
        string: "https://github.com/Criseda/NetScanner/releases?q=%22NetScanner+for+macOS%22&expanded=true")

    var body: some View {
        // The App Store updates the version that came from it.
        if let releasesPage = Self.releasesPage, !Bundle.main.isFromAppStore {
            Section {
                LabeledContent("New versions") {
                    Button("Open Releases Page") { SystemActions.open(releasesPage) }
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("NetScanner doesn’t look for new versions by itself. The releases page lists them.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A text field that only commits values `validate` accepts, and says
/// why when it does not.
private struct ValidatedField<Value>: View {
    let title: LocalizedStringKey
    @Binding var text: String
    let prompt: String
    let validate: (String) throws(InputError) -> Value

    @State private var draft = ""
    @State private var error: InputError?

    init(
        _ title: LocalizedStringKey, text: Binding<String>, prompt: String,
        validate: @escaping (String) throws(InputError) -> Value
    ) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.validate = validate
    }

    var body: some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 4) {
                TextField(title, text: $draft, prompt: Text(prompt))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(maxWidth: 160)
                if let error {
                    Text(error.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .onAppear { draft = text }
        .onChange(of: draft) {
            do throws(InputError) {
                _ = try validate(draft)
                error = nil
                // Opening Settings fills the draft, which must not save a
                // default as if it had been chosen.
                let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if value != text { text = value }
            } catch {
                self.error = error
            }
        }
    }
}

private struct AboutSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NetScanner").font(.title2.bold())
                        Text("Fast LAN discovery and port scanning, no administrator rights needed.")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Version", value: Bundle.main.versionDescription)
                LabeledContent("Scan engine", value: engineDescription)
                CopyDiagnosticsButton()
            }

            Section {
                Text("NetScanner is free software under the GNU GPL-3.0. You may run, study, share and modify it; if you distribute it, provide the source under the same license.")
                    .foregroundStyle(.secondary)
                Link("NetScanner on GitHub", destination: URL(string: "https://github.com/Criseda/NetScanner")!)
                Link("GNU GPL-3.0", destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
            }
        }
        .formStyle(.grouped)
    }

    private var engineDescription: String {
        switch app.engineStatus {
        case .checking: String(localized: "Checking…")
        case .ready(let version): "ns \(version)"
        case .unavailable: String(localized: "Unavailable")
        }
    }
}

extension Bundle {
    /// The App Store puts a receipt into every app it installs.
    fileprivate var isFromAppStore: Bool {
        FileManager.default.fileExists(
            atPath: bundleURL.appending(path: "Contents/_MASReceipt/receipt").path(percentEncoded: false))
    }

    /// "0.1.0 (1)"
    var versionDescription: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}
