import Foundation

/// A page of the server's own web app, for "Open on the server". The web app is served from the
/// server's root (beside `/api/v1`), so a page's address is the logged-in server's address and
/// its path. It logs in with its own cookie, not the app's token: Safari keeps it, so the first
/// page opened may ask to log in, and the web app then comes back to that page (its `next`).
public enum ServerPage: Equatable, Sendable {
    /// An activity's page, by the server's id for it.
    case activity(UUID)
    /// An injury's page, by its server id: one added offline has none until it's sent.
    case injury(UUID)
    /// A piece of gear's page, by Strava's id for it ("g123").
    case gear(String)
    /// Measurements: the web app has a list of them, not a page of one.
    case measurements
    /// The workout rotation, with its rules.
    case rotation
    /// Totals by week, month or year.
    case totals
    /// Your fastest best efforts at each distance (the server's 0.77.0).
    case records

    /// The page's path under the server's address, as the web app's routes name it.
    public var path: String {
        switch self {
        case let .activity(id): "activities/\(id.uuidString.lowercased())"
        case let .injury(id): "injuries/\(id.uuidString.lowercased())"
        case let .gear(id): "gear/\(id)"
        case .measurements: "measurements"
        case .rotation: "rotation"
        case .totals: "totals"
        case .records: "records"
        }
    }

    /// The page at `server`, the address the app logged in to (which may have a path of its
    /// own, for a server behind a proxy's sub-path). A gear id's odd characters are escaped.
    public func url(server: URL) -> URL {
        path.split(separator: "/").reduce(server) { url, part in url.appending(path: String(part)) }
    }
}
