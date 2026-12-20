import Foundation

public extension FakeTerminatorServer {
    /// An invite code the sample server's Admin › Invites made (`SignupLink`).
    static let sampleInviteCode = "inv_c2FtcGxlLWludml0ZS1jb2Rl"
}

/// Logging in's tokens, and signing up (the server's 0.76.0, `docs/accounts.md`, "Signing up in
/// the app"): its refusals in the order the server checks them, with its words.
extension FakeTerminatorServer {
    func issueTokens(_ state: inout State) -> (access: String, refresh: String) {
        state.tokenCounter += 1
        let tokens = (access: "access-\(state.tokenCounter)", refresh: "refresh-\(state.tokenCounter)")
        state.validAccessToken = tokens.access
        state.validRefreshToken = tokens.refresh
        return tokens
    }

    struct LoginBody: Decodable {
        var email: String
        var password: String
        var device: DeviceInfo
    }

    func routeRegister(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try decoder.decode(SignupDetails.self, from: body ?? Data())
        if state.signupsLimited {
            return (429, try encoder.encode(["detail": "Too many sign-ups from your address; try again in 60 minute(s)"]))
        }
        guard (8...128).contains(sent.password.count) else {
            let message = sent.password.count < 8
                ? "String should have at least 8 characters" : "String should have at most 128 characters"
            return (422, try encoder.encode(["detail": [["msg": message]]]))
        }
        let mode = state.signups
        if mode == .closed {
            return (403, try encoder.encode(["detail": "Sign-ups are closed. Ask an admin for an account."]))
        }
        if mode == .invite, sent.inviteCode?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
            return (403, try encoder.encode(["detail": "Sign-ups need an invite code. Ask an admin for one."]))
        }
        // The email before the code, as the server's `create_user` checks them: a retry whose
        // first try used the code up is a 409, and its login finishes it.
        let email = sent.email.lowercased()
        guard email != state.user.email.lowercased(), state.accounts[email] == nil else {
            return (409, try encoder.encode(["detail": "That email is already registered."]))
        }
        if mode == .invite {
            guard let code = sent.inviteCode, state.inviteCodes.remove(code) != nil else {
                return (403, try encoder.encode(["detail": "That invite code isn't valid, or was already used."]))
            }
        }
        state.accounts[email] = sent.password
        return (201, try encoder.encode(RegisteredUser(id: UUID(), email: sent.email)))
    }

    /// `POST /admin/invites`, as the server answers it (its routes/admin.py `create_invite`): its
    /// superusers only, a code that signs up once, lasting 7 days, and the code as a link for
    /// the fake server's address. The same `client_id` again answers the same invite (`200`, its
    /// 0.82.0; the fake keeps it for good, not 10 minutes). Each code goes in `inviteCodes`.
    func routeCreateInvite(body: Data?, state: inout State) throws -> (Int, Data?) {
        guard state.user.isSuperuser else {
            return (403, try encoder.encode(["detail": "Requires a superuser"]))
        }
        let sent = try decoder.decode(NewInvite.self, from: body ?? Data())
        if let made = state.invites[sent.clientID] {
            return (200, try encoder.encode(made))
        }
        let code = "inv_ZmFrZS1pbnZpdGUt\(state.invites.count + 1)"
        state.inviteCodes.insert(code)
        var link = URLComponents()
        link.scheme = "terminator"
        link.host = "signup"
        link.queryItems = [
            URLQueryItem(name: "v", value: "1"), URLQueryItem(name: "server", value: "http://localhost:8847"),
            URLQueryItem(name: "code", value: code),
        ]
        let invite = CreatedInvite(code: code, link: link.url!, expiresAt: .now + 7 * 86_400)  // swiftlint:disable:this force_unwrapping
        state.invites[sent.clientID] = invite
        return (201, try encoder.encode(invite))
    }
}
