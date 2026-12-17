import Foundation

// `POST /users/me/password`, as the server's 0.65.0 answers it (its routes/users.py): a wrong
// current password is `403`, a new one not 8 to 128 characters `422`. A change ends every other
// login and answers this one's new tokens, which replace the old ones (the fake server keeps one
// login: the old tokens stop working).
extension FakeTerminatorServer {
    func routeChangePassword(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try decoder.decode([String: String].self, from: body ?? Data())
        guard sent["current_password"] == state.password else {
            return (403, try encoder.encode(["detail": "Wrong password"]))
        }
        guard let new = sent["new_password"], (8...128).contains(new.unicodeScalars.count) else {
            return (422, try encoder.encode(["detail": "String should have at least 8 characters"]))
        }
        state.password = new
        let tokens = issueTokens(&state)
        return (200, try encoder.encode(["access_token": tokens.access, "refresh_token": tokens.refresh, "token_type": "bearer"]))
    }
}
