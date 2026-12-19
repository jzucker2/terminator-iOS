import Foundation

/// An "Open in the app" link from the server's web app (the server's 0.75.0):
/// `terminator://open?v=1&server=<address>&page=<path>`, where `page` is the web app page's own
/// path, the one ``ServerPage`` builds for "Open on the server", read the other way. The server's
/// `tests/app_link_cases.json` writes the format down case by case, and `ServerAppLinkTests` checks
/// this against a copy of it. A link holds ids and the server's address only, never a token.
public struct AppLink: Sendable, Equatable {
    /// The link version this app reads. The server makes a new one only for a change that would
    /// break apps.
    public static let supportedVersion = 1

    /// The server whose web app made it, as the browser reached it.
    public var server: URL
    public var page: ServerPage

    public init(server: URL, page: ServerPage) {
        self.server = server
        self.page = page
    }

    public init(url: URL) throws(AppLinkError) {
        guard url.scheme?.lowercased() == PairingLink.scheme, url.host()?.lowercased() == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw .notALink
        }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Only a version above this app's means a newer server; a missing or garbled one is a
        // broken link.
        guard let version = value("v").flatMap(Int.init), version >= 1 else { throw .notALink }
        guard version <= Self.supportedVersion else { throw .newerVersion }
        guard let server = value("server").flatMap(ServerPreset.normalizedURL) else { throw .notALink }
        guard let page = value("page").flatMap(ServerPage.init(path:)) else { throw .noScreen }
        self.init(server: server, page: page)
    }

    /// Whether it's for the server at `address` (the one the app logged in to): the same scheme,
    /// host and port, and the same path (a server behind a proxy's sub-path), whatever the case of
    /// the host, a default port written out, or a trailing `/`. Another address of the same server
    /// (a public domain, and its address at home) can't be told from another server's.
    public func isFor(server address: URL) -> Bool {
        Self.key(server) == Self.key(address)
    }

    private static func key(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : -1)
        var path = url.path()
        while path.hasSuffix("/") { path.removeLast() }
        return "\(scheme)://\(host):\(port)\(path)"
    }
}

public enum AppLinkError: Error, Equatable, LocalizedError {
    case notALink
    /// A link version this app doesn't know: the server is newer.
    case newerVersion
    /// A page the app has no screen for, or one whose id isn't one.
    case noScreen

    public var errorDescription: String? {
        switch self {
        case .notALink: "That isn't a link the app can open."
        case .newerVersion: "That link is from a newer server. Update the app, then open it again."
        case .noScreen: "The app has no screen for that link."
        }
    }
}

extension ServerPage {
    /// The pages without an id, by their path.
    private static let lists: [String: ServerPage] = [
        "measurements": .measurements, "rotation": .rotation, "totals": .totals, "records": .records
    ]

    /// The page at the web app's `path` (`activities/<id>`, `totals`), as ``path`` builds it;
    /// `nil` for a page the app has no screen for, one without the id it needs, an id that isn't
    /// one, or a list with something after it.
    public init?(path: String) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1, let page = Self.lists[parts[0]] {
            self = page
            return
        }
        switch (parts.first, parts.count) {
        case ("activities", 2): guard let id = UUID(uuidString: parts[1]) else { return nil }; self = .activity(id)
        case ("injuries", 2): guard let id = UUID(uuidString: parts[1]) else { return nil }; self = .injury(id)
        case ("gear", 2): guard !parts[1].isEmpty else { return nil }; self = .gear(parts[1])
        default: return nil
        }
    }
}
