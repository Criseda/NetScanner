import Foundation
import Synchronization

/// The last lines of what the engine said during one scan. Bounded, as a
/// scan of a /16 can say 65,000.
///
/// The engine's output arrives on background queues while the main actor
/// may read this, so the lines sit behind a mutex.
public final class EngineLog: Sendable {
    public static let maxLines = 800

    private struct State {
        var lines: [String] = []
        var total = 0
    }

    private let state = Mutex(State())

    public init() {}

    public func append(_ line: String) {
        state.withLock { state in
            state.lines.append(line)
            state.total += 1
            // Dropping many at once costs far less than one per line.
            if state.lines.count >= 2 * Self.maxLines {
                state.lines.removeFirst(Self.maxLines)
            }
        }
    }

    public var text: String {
        let (lines, total) = state.withLock { ($0.lines, $0.total) }
        let kept = lines.suffix(Self.maxLines)
        let dropped = total - kept.count
        let note = dropped > 0 ? ["(\(dropped.formatted()) earlier lines left out)"] : []
        return (note + kept).joined(separator: "\n")
    }
}
