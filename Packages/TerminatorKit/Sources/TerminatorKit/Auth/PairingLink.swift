import Foundation

/// A QR code's login: the server, and a pairing code for `POST /auth/device-pair`. The server's
/// Settings › Logins shows it as a link, `terminator://pair?v=1&server=<address>&code=<code>`,
/// and as the code alone, to type in (see the server's `docs/accounts.md`, "Logging in with a
/// QR code"). A code works once, for 5 minutes.
public struct PairingLink: Sendable, Equatable {
    public static let scheme = "terminator"
    /// The link version this app reads. The server makes a new one only for changes that would
    /// break apps.
    public static let supportedVersion = 1

    public var server: URL
    /// Normalized: upper case, in three groups of four (`K7Q2-M9XD-4TPA`).
    public var code: String

    /// From a scanned or opened link.
    public init(url: URL) throws(PairingLinkError) {
        guard url.scheme?.lowercased() == Self.scheme, url.host()?.lowercased() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw .notALoginCode
        }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Only a version above this app's means a newer server; a missing or garbled one is a
        // broken link.
        guard let version = value("v").flatMap(Int.init), version >= 1 else { throw .notALoginCode }
        guard version <= Self.supportedVersion else { throw .newerVersion }
        guard let server = value("server") else { throw .badServer }
        try self.init(server: server, code: value("code") ?? "")
    }

    /// From a code typed in, for the server typed beside it (read as the login screen reads it:
    /// `https://` assumed).
    public init(server: String, code: String) throws(PairingLinkError) {
        guard let url = ServerPreset.normalizedURL(server) else { throw .badServer }
        guard let normalized = Self.normalizedCode(code) else { throw .badCode }
        self.server = url
        self.code = normalized
    }

    /// The code as the server shows it, or `nil` if it can't be one: 12 characters of Crockford's
    /// base32 (digits and letters but I, L, O and U). Case, spaces and dashes don't matter.
    public static func normalizedCode(_ text: String) -> String? {
        let characters = text.uppercased().filter { $0 != "-" && !$0.isWhitespace }
        let alphabet = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        guard characters.count == 12, characters.allSatisfy(alphabet.contains) else { return nil }
        let groups = stride(from: 0, to: 12, by: 4).map { start in
            String(characters.dropFirst(start).prefix(4))
        }
        return groups.joined(separator: "-")
    }
}

public enum PairingLinkError: Error, Equatable, LocalizedError {
    case notALoginCode
    /// A link version this app doesn't know: the server is newer.
    case newerVersion
    case badServer
    case badCode

    public var errorDescription: String? {
        switch self {
        case .notALoginCode: "That isn't a terminator login code."
        case .newerVersion: "That login code is from a newer server. Update the app, then scan it again."
        case .badServer: "The login code's server address isn't one the app can use."
        case .badCode: "A login code is 12 letters and digits, like K7Q2-M9XD-4TPA."
        }
    }
}
