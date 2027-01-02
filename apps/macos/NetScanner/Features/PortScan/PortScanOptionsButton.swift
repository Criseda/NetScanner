import NetScannerKit
import SwiftUI

/// The timeout for one port scan. It is needed only on slow links, so it
/// stays behind this button, which shows it once it is set: a timeout
/// nobody sees could make every scan slow.
struct PortScanOptionsButton: View {
    /// Milliseconds as typed; empty is automatic.
    @Binding var timeoutText: String
    @State private var showsOptions = false

    private var timeout: ProbeTimeout? { try? ProbeTimeout.parse(timeoutText) }

    private var title: String {
        if let timeout {
            String(localized: "Timeout \(timeout.milliseconds.formatted()) ms")
        } else {
            String(localized: "Options")
        }
    }

    var body: some View {
        Button {
            showsOptions.toggle()
        } label: {
            Label(title, systemImage: "slider.horizontal.3")
                .labelStyle(OptionalTitleLabelStyle(showsTitle: timeout != nil))
        }
        .accessibilityLabel(title)
        .help("Timeout for this scan")
        .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
            PortScanOptionsPopover(timeoutText: $timeoutText)
        }
    }
}

/// An icon that gets its title only when there is something to say. One
/// style for both keeps the button, and so its popover, the same view
/// while the timeout is typed.
private struct OptionalTitleLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if showsTitle {
                configuration.title.monospacedDigit()
            }
        }
    }
}

private struct PortScanOptionsPopover: View {
    @Binding var timeoutText: String
    @Environment(\.dismiss) private var dismiss

    private var error: InputError? {
        Result { () throws(InputError) in try ProbeTimeout.parse(timeoutText) }.error
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Timeout per port") {
                HStack(spacing: 4) {
                    TextField("Timeout per port", text: $timeoutText, prompt: Text("Automatic"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 90)
                        .onSubmit { dismiss() }
                    Text("ms")
                }
            }
            if let error {
                Text(error.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text("Leave it empty to let NetScanner learn the right wait from the host’s answers (100–500 ms). Set it only for links slower than that.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 280)
    }
}
