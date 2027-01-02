import Foundation

/// How a browser opens the web page of a port. The engine says which.
public enum WebScheme: String, Hashable, Sendable {
    case http, https
}

/// One open TCP port, named from the engine's embedded port table.
public struct OpenPort: Identifiable, Hashable, Sendable {
    public let port: UInt16
    /// Display name, e.g. "SSH" or "Home Assistant".
    public let service: String?
    /// The service IANA officially registers for the port; nil when the
    /// name comes only from common use.
    public let iana: String?
    public let description: String?
    public let category: PortCategory?
    /// Set by the engine for a port known to serve a web page.
    public let web: WebScheme?

    public var id: UInt16 { port }

    public init(
        port: UInt16, service: String? = nil, iana: String? = nil,
        description: String? = nil, category: PortCategory? = nil, web: WebScheme? = nil
    ) {
        self.port = port
        self.service = service
        self.iana = iana
        self.description = description
        self.category = category
        self.web = web
    }

    /// The description, unless it only repeats a name already shown
    /// (IANA registers many ports with their own name as description).
    public var distinctDescription: String? {
        guard let description else { return nil }
        let repeatsName = [service, iana].contains {
            $0?.caseInsensitiveCompare(description) == .orderedSame
        }
        return repeatsName ? nil : description
    }

    /// Whether "Open in Browser" makes sense. The engine says so; the
    /// category stands in for a scheme this app does not know.
    public var isWeb: Bool { web != nil || category == .web }

    /// The engine's scheme. Without one it is HTTPS when the names say so,
    /// and HTTP otherwise.
    public var webScheme: String {
        if let web { return web.rawValue }
        let names = [service, iana].compactMap { $0?.lowercased() }
        return names.contains { $0.contains("https") } ? "https" : "http"
    }

    /// The scheme that the menu of a port offers as well. The engine gives
    /// the usual one, but most of these services can be set up with the
    /// other, such as Webmin without TLS behind a proxy. Nil on 80 and 443,
    /// which stand for HTTP and HTTPS themselves.
    public var otherWebScheme: WebScheme? {
        guard isWeb, port != 80, port != 443 else { return nil }
        return webScheme == "https" ? .http : .https
    }

    /// The address of the web page, with the usual scheme unless another is
    /// given.
    public func webURL(host: IPv4, scheme: WebScheme? = nil) -> URL? {
        URL(string: "\(scheme?.rawValue ?? webScheme)://\(host):\(port)")
    }

    /// "22 SSH", for one-line summaries.
    public var shortText: String {
        service.map { "\(port) \($0)" } ?? "\(port)"
    }

    /// Everything searchable about the port, for the search field.
    public func matches(_ query: String) -> Bool {
        String(port).contains(query)
            || [service, iana, description, category?.label].contains {
                $0?.localizedStandardContains(query) ?? false
            }
    }
}

extension Collection<OpenPort> {
    /// "22 SSH, 80 HTTP, +2 more" for a table cell.
    public func summary(limit: Int = 3) -> String {
        guard !isEmpty else { return String(localized: "None open", bundle: .module) }
        let sorted = self.sorted { $0.port < $1.port }
        let shown = sorted.prefix(limit).map(\.shortText).joined(separator: ", ")
        let hidden = count - limit
        return hidden > 0
            ? String(localized: "\(shown), +\(hidden) more", bundle: .module) : shown
    }
}
