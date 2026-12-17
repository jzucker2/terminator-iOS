import Foundation
import TerminatorKit

// The login and password: online only, never queued, showing the server's error.
extension AppModel {
    /// Changes the password. This phone stays logged in, with new tokens; every other login
    /// ends. A wrong current password is a `403` and changes nothing.
    func changePassword(current: String, new: String) async throws {
        do {
            try await api.changePassword(current: current, new: new)
        } catch APIError.http(status: 403, _) {
            throw APIError.http(status: 403, detail: "Your current password is wrong.")
        } catch let error as APIError where error.isOffline {
            // Maybe sent, maybe not: the answer is all that says. Never sent again by itself.
            throw APIError.transport("The server didn't answer, so your password may or may not have changed. "
                + "If you're asked to log in, try the new one.")
        }
    }

    /// Gets new login tokens now, to check the login still works.
    func refreshLogin() async throws {
        try await api.refreshLogin()
    }
}
