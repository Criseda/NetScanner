import Foundation

/// What a bug report needs: the versions, and what the engine said during
/// a scan. Kept in memory only. Each screen has its own, as their scans
/// can run at the same time.
///
/// The report is English in every language, since it is read by whoever
/// fixes the bug.
@MainActor
public final class Diagnostics {
    /// Of the screen where a scan started, or something failed, last.
    public private(set) static var latest = Diagnostics()

    private var log = EngineLog()
    private var error: EngineError?

    public init() {}

    /// Starts over, and returns the log for the new scan. A scan that is
    /// still winding down keeps writing to its own.
    public func scanStarted() -> EngineLog {
        log = EngineLog()
        error = nil
        Self.latest = self
        return log
    }

    public func failed(_ error: EngineError) {
        self.error = error
        Self.latest = self
    }

    /// `versions` has the app, the engine and macOS, one per line.
    /// `isPrivate` leaves out what tells about the network: see
    /// ``redacted(_:)``.
    public func report(versions: String, isPrivate: Bool) -> String {
        var parts = [versions]
        if let error { parts.append("Error: \(error.reportText)") }
        let output = log.text
        parts.append(output.isEmpty ? "No scan since the app was opened." : "Output of the last scan:\n\(output)")
        let text = Self.withoutUserFolder(
            parts.joined(separator: "\n\n") + "\n", folder: NSHomeDirectory())
        return isPrivate ? Self.redacted(text) : text
    }

    /// Replaces addresses, MAC addresses and the names of devices. Each
    /// gets a number, so that the report still shows which lines are
    /// about the same device. Manufacturers and ports stay: they help to
    /// find a bug, and say little without the rest.
    nonisolated public static func redacted(_ text: String) -> String {
        // Regular expressions match scalars here, not characters: a name
        // that starts with a combining mark would hide the quote before it.
        //
        // The first group of each is what stands before the value. Swift's
        // have no lookbehind.
        let cutOff = #/("\s*:\s*")(?:[^"\\\r\n]|\\[^\r\n])*\\?(?=[\r\n]|\z)/#
            .matchingSemantics(.unicodeScalar)
        let hostname = #/("hostname"\s*:\s*")((?:[^"\\\r\n]|\\.)*)"/#
            .matchingSemantics(.unicodeScalar)
        let ip = #/(^|[^0-9.])([0-9]{1,3}(?:\.[0-9]{1,3}){3})(?![0-9.]*[0-9])/#
            .matchingSemantics(.unicodeScalar)
        let mac = #/(^|[^0-9a-fA-F:\-])([0-9a-fA-F]{2}(?:[:\-][0-9a-fA-F]{2}){5})(?![0-9a-fA-F:\-])/#
            .matchingSemantics(.unicodeScalar)

        var names = Numbering("name")
        var addresses = Numbering("ip")
        var macAddresses = Numbering("mac")
        // A stopped engine can leave half a line. Half a name or address
        // tells enough, and the other patterns do not know it, so a value
        // without an end goes whole.
        let whole = text.replacing(cutOff) { "\($0.output.1)(cut off)" }
        // Names first, as one can hold an address ("ip-192-168-1-7").
        return
            whole
            .replacing(hostname) { "\($0.output.1)\(names.number(of: $0.output.2))\"" }
            .replacing(ip) { "\($0.output.1)\(addresses.number(of: $0.output.2))" }
            .replacing(mac) { "\($0.output.1)\(macAddresses.number(of: $0.output.2))" }
    }

    /// The app can be below the user's folder, which has their name.
    nonisolated public static func withoutUserFolder(_ text: String, folder: String) -> String {
        folder.isEmpty
            ? text : text.replacingOccurrences(of: folder, with: "~", options: .caseInsensitive)
    }
}

/// Gives each value a number, and the same value the same one.
private struct Numbering {
    private let what: String
    private var known: [String: String] = [:]

    init(_ what: String) {
        self.what = what
    }

    mutating func number(of value: Substring) -> String {
        let key = value.lowercased()
        if let number = known[key] { return number }
        let number = "\(what)-\(known.count + 1)"
        known[key] = number
        return number
    }
}

extension EngineError {
    /// The message with its reason. What the engine wrote before it
    /// stopped is not repeated: it is in the log.
    public var reportText: String {
        if case .failed = self { return localizedDescription }
        return [localizedDescription, failureReason].compactMap(\.self).joined(separator: " ")
    }
}
