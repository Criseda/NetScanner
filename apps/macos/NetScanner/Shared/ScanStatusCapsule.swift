import NetScannerKit
import SwiftUI

/// Floating progress for a running scan, over the bottom of the results.
///
/// It is the one piece of custom glass in the app: chrome that floats
/// over content is what Liquid Glass is for.
struct ScanStatusCapsule: View {
    let progress: ScanProgress?
    /// What is being scanned, e.g. "192.168.1.0/24".
    let target: String
    /// Port scans show the time left when this is given; the phases of a
    /// discovery are too short for it.
    var tracker: ProgressTracker?
    /// The scan is held until the user answers the Local Network prompt.
    var waitingForPermission = false

    var body: some View {
        HStack(spacing: 10) {
            if waitingForPermission {
                ProgressView()
                    .controlSize(.small)
                Text("Waiting for Local Network access…")
                    .lineLimit(1)
            } else if let progress {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                Text("\(progress.phase.label) \(target)")
                    .lineLimit(1)
                SteadyWidthText(progress.countText, widest: [progress.widestCountText])
                if progress.phase == .ports, let tracker {
                    // Once a second, so that it also counts down between
                    // two progress events.
                    TimelineView(.periodic(from: tracker.phaseStarted, by: 1)) { _ in
                        SteadyWidthText(
                            tracker.timeLeftText(at: .now), widest: ScanProgress.widestTimeLeftTexts)
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                Text("Starting scan of \(target)…")
                    .lineLimit(1)
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Changing text that always takes the room of the widest one it can
/// show, so that the capsule keeps its size while the numbers change.
private struct SteadyWidthText: View {
    let text: String
    let widest: [String]

    init(_ text: String, widest: [String]) {
        self.text = text
        self.widest = widest
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(widest, id: \.self) { Text($0).hidden() }
            Text(text)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(.default, value: text)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

#Preview {
    VStack(spacing: 20) {
        ScanStatusCapsule(progress: nil, target: "192.168.1.0/24")
        ScanStatusCapsule(progress: nil, target: "192.168.1.0/24", waitingForPermission: true)
        ScanStatusCapsule(
            progress: ScanProgress(phase: .sweep, done: 120, total: 254), target: "192.168.1.0/24")
        ScanStatusCapsule(
            progress: ScanProgress(phase: .identify, done: 3, total: 9), target: "192.168.1.0/24")
        ScanStatusCapsule(
            progress: ScanProgress(phase: .ports, done: 20_000, total: 65_535), target: "192.168.1.20",
            tracker: ProgressTracker(scanStarted: .now))
    }
    .padding(40)
}
