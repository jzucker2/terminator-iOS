import Foundation

/// An invite to sign up (the server's 0.76.0): the server, and an invite code for
/// `POST /auth/register`. The server's Admin › Invites shows it as a link,
/// `terminator://signup?v=1&server=<address>&code=<invite code>`, and as a QR code of the link
/// (see the server's `docs/accounts.md`, "Signing up in the app"). Like the code, it works once,
/// until the invite expires.
public struct SignupLink: Sendable, Equatable {
    /// The link version this app reads. The server's invite links have their own version,
    /// apart from a pairing link's.
    public static let supportedVersion = 1

    public var server: URL
    /// As the server wrote it: an invite code is matched as it is, so it isn't normalized.
    public var code: String

    public init(url: URL) throws(SignupLinkError) {
        guard url.scheme?.lowercased() == PairingLink.scheme, url.host()?.lowercased() == "signup",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw .notAnInvite
        }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let version = value("v").flatMap(Int.init), version >= 1 else { throw .notAnInvite }
        guard version <= Self.supportedVersion else { throw .newerVersion }
        guard let server = value("server").flatMap(ServerPreset.normalizedURL) else { throw .badServer }
        guard let code = value("code")?.trimmingCharacters(in: .whitespaces), !code.isEmpty else { throw .noCode }
        self.server = server
        self.code = code
    }
}

public enum SignupLinkError: Error, Equatable, LocalizedError {
    case notAnInvite
    /// A link version this app doesn't know: the server is newer.
    case newerVersion
    case badServer
    case noCode

    public var errorDescription: String? {
        switch self {
        case .notAnInvite: "That isn't a terminator invite."
        case .newerVersion: "That invite is from a newer server. Update the app, then open it again."
        case .badServer: "The invite's server address isn't one the app can use."
        case .noCode: "That invite has no code. Ask for a new one."
        }
    }
}

/// A sign-up the server refused for a reason of the app's own telling (its other refusals
/// come as ``APIError/http(status:detail:)``, with the server's words).
public enum SignupError: Error, Equatable, LocalizedError {
    /// `409`, and the same email and password don't log in: the email has an account already.
    case emailTaken

    public var errorDescription: String? {
        switch self {
        case .emailTaken: "That email already has an account. Log in with it instead, or use another email."
        }
    }
}
