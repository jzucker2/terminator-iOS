import Foundation

/// A new invite to sign up, as `POST /admin/invites` answers it (the server's superusers only):
/// the only time its code is shown, since the server keeps just a hash (and, for 10 minutes, a
/// copy to answer the same `client_id` again). It lasts the server's default, 7 days, and works
/// once.
public struct CreatedInvite: Codable, Sendable, Equatable {
    public var code: String
    /// The code as a link for the app (`terminator://signup`, the server's 0.76.0), for the
    /// server's address as the request reached it.
    public var link: URL
    public var expiresAt: Date

    public init(code: String, link: URL, expiresAt: Date) {
        self.code = code
        self.link = link
        self.expiresAt = expiresAt
    }

    private enum CodingKeys: String, CodingKey {
        case code, link
        case expiresAt = "expires_at"
    }
}

/// `POST /admin/invites`'s body: the server's defaults, and the app's own id for the invite
/// (`client_id`, the server's 0.82.0), so the same request sent again gets the same invite.
struct NewInvite: Codable, Sendable {
    var clientID: String

    private enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
    }
}
