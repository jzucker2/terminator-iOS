import Foundation

public enum APIError: Error, Equatable, Sendable, LocalizedError {
    /// The server couldn't be reached: no network, or the server is down. Worth retrying later.
    case offline(String)
    /// The connection was lost, or too slow, once the request may have reached the server: it may have
    /// done what was asked. Otherwise as ``offline(_:)``.
    case noAnswer(String)
    /// The login is gone (expired refresh token, device removed, logged out everywhere).
    case unauthorized
    /// There's no login to use.
    case notLoggedIn
    /// The server answered with an error status; `detail` is its message, when it sent one.
    case http(status: Int, detail: String?)
    case decoding(String)
    case invalidResponse
    case transport(String)

    init(urlError: URLError) {
        switch urlError.code {
        case .networkConnectionLost, .timedOut:
            self = .noAnswer(urlError.localizedDescription)
        case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
            self = .offline(urlError.localizedDescription)
        default:
            self = .transport(urlError.localizedDescription)
        }
    }

    /// Whether trying the same request again later could work. Permanent failures (a `422`, a
    /// `403` without Strava write permission) won't, so queued changes that hit one are dropped.
    public var isRetryable: Bool {
        switch self {
        case .offline, .noAnswer, .transport, .invalidResponse:
            return true
        case let .http(status, _):
            return status == 408 || status == 429 || status >= 500
        case .unauthorized, .notLoggedIn, .decoding:
            return false
        }
    }

    public var isOffline: Bool {
        switch self {
        case .offline, .noAnswer: true
        default: false
        }
    }

    /// Whether the server certainly didn't do what was asked: it never got it, or wanted a login.
    var neverArrived: Bool {
        switch self {
        case .offline, .unauthorized, .notLoggedIn: true
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .offline(message), let .noAnswer(message):
            return "Can't reach the server (\(message))."
        case .unauthorized:
            return "Your login has expired. Log in again."
        case .notLoggedIn:
            return "You're not logged in."
        case let .http(status, detail):
            return detail ?? "The server answered \(status)."
        case let .decoding(message):
            return "Unexpected answer from the server: \(message)"
        case .invalidResponse:
            return "Unexpected answer from the server."
        case let .transport(message):
            return message
        }
    }
}

/// FastAPI errors: `{"detail": "..."}`, or for validation errors a list of `{"msg": ...}`.
struct ServerErrorBody: Decodable {
    let message: String?

    private struct ValidationItem: Decodable {
        let msg: String?
    }

    private enum CodingKeys: String, CodingKey {
        case detail
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? container.decode(String.self, forKey: .detail) {
            message = text
        } else if let items = try? container.decode([ValidationItem].self, forKey: .detail) {
            let joined = items.compactMap(\.msg).joined(separator: "; ")
            message = joined.isEmpty ? nil : joined
        } else {
            message = nil
        }
    }
}
