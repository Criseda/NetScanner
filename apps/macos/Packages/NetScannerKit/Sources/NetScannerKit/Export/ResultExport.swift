import Foundation

/// Plain-text forms of scan results, for the clipboard and for files.
///
/// The files are for scripts: they have the same columns as those of the
/// Windows app, with names that do not change with the language
/// (`protocol/export` at the top of the repository has an example of each).
/// Only add new columns, at the end. Copied rows are for people, and have
/// the headings of the tables.
public enum ResultExport {
    // MARK: Hosts

    private static var hostHeaders: [String] {
        [
            String(localized: "Name", bundle: .module),
            String(localized: "IP Address", bundle: .module),
            String(localized: "Manufacturer", bundle: .module),
            String(localized: "MAC Address", bundle: .module),
            String(localized: "Found Via", bundle: .module),
            String(localized: "Open Ports", bundle: .module),
            String(localized: "Found At", bundle: .module),
            String(localized: "Kind", bundle: .module),
            String(localized: "Status", bundle: .module),
        ]
    }

    /// What the last scan says about a device, compared with earlier ones.
    /// One that it did not see is not new, however late it first showed up.
    private enum Status: String {
        /// As in the files of the Windows app.
        case new, notSeen = "not_seen"

        var label: String {
            switch self {
            case .new: String(localized: "New", bundle: .module)
            case .notSeen: String(localized: "Not seen in this scan", bundle: .module)
            }
        }
    }

    /// Those not seen come last, as on screen.
    private static func withStatus(
        _ hosts: some Sequence<DiscoveredHost>, notSeen: [DiscoveredHost]
    ) -> [(host: DiscoveredHost, status: Status?)] {
        var rows: [(host: DiscoveredHost, status: Status?)] = []
        for host in hosts { rows.append((host, host.isNew ? .new : nil)) }
        for host in notSeen { rows.append((host, .notSeen)) }
        return rows
    }

    private static func row(_ host: DiscoveredHost, isThisMac: Bool, status: Status?) -> [String] {
        [
            host.hostname ?? "", host.ip.description, host.vendor ?? "", host.macAddress ?? "",
            host.source.label,
            // All of them; `summary` is only asked for its "None open".
            host.openPorts.map { $0.summary(limit: $0.count) } ?? "",
            // With the day, as rows may be pasted and read much later.
            host.foundAt.formatted(date: .numeric, time: .standard),
            isThisMac || host.kind != nil ? host.kindLabel(isThisMac: isThisMac) : "",
            status?.label ?? "",
        ]
    }

    /// `notSeen` are devices of earlier scans that the last one did not see.
    /// Their time is when they last were.
    public static func csv(_ hosts: some Sequence<DiscoveredHost>, notSeen: [DiscoveredHost] = []) -> String {
        csv(
            headers: [
                "ip_address", "hostname", "mac_address", "vendor", "source", "found_at", "ports", "kind", "status",
            ],
            rows: withStatus(hosts, notSeen: notSeen).map { host, status in
                [
                    host.ip.description, host.hostname ?? "", host.macAddress ?? "", host.vendor ?? "",
                    host.source.label, localTimestamp(host.foundAt), portList(host.openPorts ?? []),
                    host.kind?.engineValue ?? "",
                    status?.rawValue ?? "",
                ]
            })
    }

    /// "2026-10-01T18:30:05", in this Mac's time zone, as the Windows app writes it.
    private static func localTimestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false))
    }

    private static func portList(_ ports: [OpenPort]) -> String {
        ports.sorted { $0.port < $1.port }.map(\.shortText).joined(separator: ", ")
    }

    /// Tab-separated, so it pastes into Numbers or a spreadsheet as cells
    /// and still reads fine in a note. `ownAddresses` are those of this Mac,
    /// whose kind is "This Mac" as on screen. A file has the engine's kind.
    public static func tabSeparated(
        _ hosts: some Sequence<DiscoveredHost>, notSeen: [DiscoveredHost] = [], ownAddresses: Set<IPv4> = []
    ) -> String {
        tabSeparated(
            headers: hostHeaders,
            rows: withStatus(hosts, notSeen: notSeen).map { host, status in
                // Another device had the address if it was not seen.
                row(host, isThisMac: status != .notSeen && ownAddresses.contains(host.ip), status: status)
            })
    }

    // MARK: Ports

    private static var portHeaders: [String] {
        [
            String(localized: "Port", bundle: .module),
            String(localized: "Service", bundle: .module),
            String(localized: "Category", bundle: .module),
            String(localized: "IANA Name", bundle: .module),
            String(localized: "Description", bundle: .module),
        ]
    }

    private static func row(_ port: OpenPort) -> [String] {
        [
            String(port.port), port.service ?? "", port.category?.label ?? "", port.iana ?? "",
            port.distinctDescription ?? "",
        ]
    }

    /// `host` is the one the ports were found on, so the file says it too.
    public static func csv(_ ports: some Sequence<OpenPort>, host: IPv4) -> String {
        csv(
            headers: ["ip_address", "port", "service", "iana_service", "category", "description"],
            rows: ports.map { port in
                [
                    host.description, String(port.port), port.service ?? "", port.iana ?? "",
                    port.category?.label ?? "", port.description ?? "",
                ]
            })
    }

    public static func tabSeparated(_ ports: some Sequence<OpenPort>) -> String {
        tabSeparated(headers: portHeaders, rows: ports.map(row))
    }

    // MARK: Formats

    /// RFC 4180: fields with commas, quotes or line breaks are quoted,
    /// quotes doubled, lines end in CRLF.
    static func csv(headers: [String], rows: [[String]]) -> String {
        ([headers] + rows)
            .map { $0.map(csvField).joined(separator: ",") }
            .joined(separator: "\r\n") + "\r\n"
    }

    // The fields below are read by Unicode scalar, not by `Character`: to
    // Swift, a `=` or `"` with a combining accent after it is one other
    // character, but a spreadsheet still sees the `=` or `"`.

    private static func csvField(_ text: String) -> String {
        let field = withoutFormula(text)
        guard field.unicodeScalars.contains(where: { ",\"\r\n".unicodeScalars.contains($0) }) else {
            return field
        }
        var quoted = "\""
        for scalar in field.unicodeScalars {
            if scalar == "\"" { quoted.unicodeScalars.append(scalar) }
            quoted.unicodeScalars.append(scalar)
        }
        return quoted + "\""
    }

    /// Devices choose their own names, and a spreadsheet runs a cell that
    /// starts with one of these as a formula. A `'` in front makes it text,
    /// as in the Windows app (`Csv.cs`).
    private static func withoutFormula(_ field: String) -> String {
        guard let first = field.unicodeScalars.first, "=+-@".unicodeScalars.contains(first) else { return field }
        return "'" + field
    }

    static func tabSeparated(headers: [String], rows: [[String]]) -> String {
        ([headers] + rows)
            .map { $0.map(tsvField).joined(separator: "\t") }
            .joined(separator: "\n") + "\n"
    }

    /// One cell of copied rows. A `"` in front would start a quoted cell,
    /// which can hide a formula or swallow the cells after it, so it becomes
    /// text as well. A file needs no such rule: there it is always quoted.
    private static func tsvField(_ field: String) -> String {
        let cell = field.unicodeScalars.first == "\"" ? "'" + field : withoutFormula(field)
        return String(cell.map { $0 == "\t" || $0.isNewline ? " " : $0 })
    }

    // MARK: Saving

    /// Why a file was not saved, to show to the user. Nil when it was, and
    /// when the user cancelled, who needs no message about that.
    public static func failureReason(_ result: Result<URL, any Error>) -> String? {
        guard case .failure(let error) = result else { return nil }
        if error is CancellationError || (error as? CocoaError)?.code == .userCancelled { return nil }
        return error.localizedDescription
    }
}
