import Foundation

/// Who may sign up on a server (`GET /auth/signups`, the server's 0.76.0, no login needed).
public enum SignupPolicy: String, Codable, Sendable, Equatable {
    /// Anyone who can reach the server.
    case open
    /// Only with an invite code from an admin.
    case invite
    /// Nobody: an admin makes accounts.
    case closed
}

struct SignupsDTO: Codable, Sendable {
    var signups: SignupPolicy

    private enum CodingKeys: String, CodingKey {
        case signups
    }
}

/// A sign-up, as `POST /auth/register` takes it. `full_name` and `invite_code` are left out
/// when nil.
public struct SignupDetails: Codable, Sendable, Equatable {
    public var email: String
    public var password: String
    public var fullName: String?
    public var inviteCode: String?

    public init(email: String, password: String, fullName: String? = nil, inviteCode: String? = nil) {
        self.email = email
        self.password = password
        self.fullName = fullName
        self.inviteCode = inviteCode
    }

    private enum CodingKeys: String, CodingKey {
        case email, password
        case fullName = "full_name"
        case inviteCode = "invite_code"
    }
}

/// `POST /auth/register`'s answer: the new user, and no tokens (the app logs in next).
struct RegisteredUser: Codable, Sendable {
    var id: UUID
    var email: String

    private enum CodingKeys: String, CodingKey {
        case id, email
    }
}
