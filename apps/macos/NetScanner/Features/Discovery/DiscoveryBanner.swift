import SwiftUI

/// Says why no scan can run, above devices that are listed from an earlier
/// one. An empty table says it in its middle instead.
struct DiscoveryBanner<Actions: View>: View {
    let title: LocalizedStringKey
    let message: String
    let symbolName: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: symbolName)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).bold()
                    Text(message).foregroundStyle(.secondary)
                }
                Spacer()
                actions
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
        }
        .background(.bar)
    }
}
