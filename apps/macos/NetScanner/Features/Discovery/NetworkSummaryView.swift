import NetScannerKit
import SwiftUI

/// The network at a glance, in the inspector while no device is selected.
/// What changes is large, what stays the same is small.
struct NetworkSummaryView: View {
    let summary: NetworkSummary

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(systemName: "network")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                    Text("Network Summary")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity)
            }

            // The time of a scan never comes without its devices.
            if summary.devices != nil {
                Section {
                    figures
                }
            }

            Section {
                SummaryRow("Network", summary.network)
                SummaryRow("This Mac", summary.thisMac?.description)
                SummaryRow("Router", summary.router?.description)
                SummaryRow("Address Range", summary.range.description)
            } footer: {
                Text("Select a device to see its details.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var figures: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Below each other when the numbers are long or the text is large.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) { counts }
                VStack(alignment: .leading, spacing: 12) { counts }
            }
            if let lastScan = summary.lastScan {
                // Keeps "5 minutes ago" true.
                TimelineView(.periodic(from: lastScan, by: 60)) { context in
                    SummaryFigure("Last Scan", lastScan.ageText(now: context.date))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var counts: some View {
        SummaryFigure("Devices", summary.devices?.formatted())
        SummaryFigure("New", summary.new?.formatted())
        SummaryFigure("Unidentified", summary.unidentified?.formatted())
    }
}

/// A large figure under a small label. Nothing while it is not known.
private struct SummaryFigure: View {
    let label: LocalizedStringKey
    let value: String?

    init(_ label: LocalizedStringKey, _ value: String?) {
        self.label = label
        self.value = value
    }

    var body: some View {
        if let value {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title)
                    .monospacedDigit()
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityValue(value)
        }
    }
}

/// A fact that stays the same. Nothing while it is not known.
private struct SummaryRow: View {
    let label: LocalizedStringKey
    let value: String?

    init(_ label: LocalizedStringKey, _ value: String?) {
        self.label = label
        self.value = value
    }

    var body: some View {
        if let value {
            LabeledContent(label) {
                Text(value)
                    .monospacedDigit()
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityValue(value)
        }
    }
}

#Preview("After a scan") {
    if let subnet = try? Subnet(validating: "192.168.1.0/24"),
        let summary = NetworkSummary(
            subnet: subnet,
            scan: ListedScan(
                of: subnet, savedAt: .now.addingTimeInterval(-300), isCompared: true, isIdentified: true),
            devices: .init(all: 14, new: 2, unidentified: 3),
            connection: { _ in
                NetworkConnection(name: "Wi-Fi", address: IPv4(192, 168, 1, 20), router: IPv4(192, 168, 1, 1))
            })
    {
        NetworkSummaryView(summary: summary)
            .frame(width: 300, height: 480)
    }
}

#Preview("A range this Mac is not on") {
    if let subnet = try? Subnet(validating: "10.9.0.0/24"),
        let summary = NetworkSummary(subnet: subnet, scan: nil, devices: .none, connection: { _ in nil })
    {
        NetworkSummaryView(summary: summary)
            .frame(width: 300, height: 320)
    }
}
