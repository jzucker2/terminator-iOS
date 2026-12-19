import Foundation
import TerminatorKit

/// What the sign-up sheet starts with: the login screen's server, or an invite's server and
/// code (`terminator://signup`, the server's 0.76.0).
struct SignupStart: Identifiable, Equatable {
    let id = UUID()
    var server: String
    var inviteCode = ""
}

/// Signing up in the app (the server's 0.76.0, its `docs/accounts.md`, "Signing up in the app"):
/// ask whether the server takes sign-ups, sign up, then log in as a password login does.
extension AppModel {
    static let inviteTitle = "Opening an invite"

    /// Who may sign up on `server` (the login screen's text): nil when it can't be told, from an
    /// address that doesn't read, a server that can't be reached, or one older than 0.76.0.
    func signupPolicy(for server: String) async -> SignupPolicy? {
        guard let url = ServerPreset.normalizedURL(server) else { return nil }
        return try? await api.signupPolicy(server: url)
    }

    /// Makes an account on `server` and logs in to it. An empty name or code isn't sent.
    func signUp(server: String, email: String, password: String, name: String, inviteCode: String) async throws {
        guard let url = ServerPreset.normalizedURL(server) else {
            throw APIError.transport("Enter the server's address, like \(Self.defaultServer).")
        }
        let name = name.trimmingCharacters(in: .whitespaces)
        let code = inviteCode.trimmingCharacters(in: .whitespaces)
        try await logIn(to: url) {
            let details = SignupDetails(
                email: email.trimmingCharacters(in: .whitespaces), password: password,
                fullName: name.isEmpty ? nil : name, inviteCode: code.isEmpty ? nil : code
            )
            try await api.signUp(server: url, details, device: deviceInfo())
        }
    }

    /// A `terminator://signup` link (an invite from the server's Admin): opens sign-up with its
    /// server and code filled in. For someone without an account, so not while logged in.
    func openInvite(_ url: URL) {
        let invite: SignupLink
        do {
            invite = try SignupLink(url: url)
        } catch {
            say(error.localizedDescription, title: Self.inviteTitle)
            return
        }
        guard phase == .loggedOut else {
            say("You're already logged in. To sign up with this invite, log out first, then open it again.",
                title: Self.inviteTitle)
            return
        }
        loginMessage = nil
        signupStart = SignupStart(server: invite.server.absoluteString, inviteCode: invite.code)
    }
}
