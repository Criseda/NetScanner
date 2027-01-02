import Foundation

/// A JSON file with results of earlier scans. Both kinds of results, the
/// devices and the ports, are kept the same way.
struct SavedFile<Content: Codable>: Sendable where Content: Sendable {
    let url: URL

    /// Older results are forgotten: they say little about a device now.
    /// PRIVACY.md names this time.
    static var maxAge: TimeInterval { 90 * 24 * 60 * 60 }

    /// A missing or damaged file is an empty one: nil. One that is there
    /// but cannot be read now throws, so that it is not replaced.
    func load() throws -> Content? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Content.self, from: data)
    }

    /// Best effort: the results are still on screen.
    func save(_ content: Content) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        do {
            let data = try encoder.encode(content)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Only this user may read it: it lists the devices at home.
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path(percentEncoded: false))
        } catch {
            return
        }
    }

    /// False when the results are still on the disk.
    func delete() -> Bool {
        let path = url.path(percentEncoded: false)
        try? FileManager.default.removeItem(atPath: path)
        return !FileManager.default.fileExists(atPath: path)
    }
}

extension URL {
    /// Where the app keeps the results of scans. The tests use folders of
    /// their own.
    public static var savedResults: URL {
        .applicationSupportDirectory.appending(path: "NetScanner", directoryHint: .isDirectory)
    }
}
