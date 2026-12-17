import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Changing the password, from Settings › Account.
extension AppModelTests {
    @Test func changingThePasswordKeepsThisPhoneLoggedIn() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        try await model.changePassword(current: "password", new: "a longer one")
        #expect(server.withState { $0.password } == "a longer one")
        #expect(model.phase == .loggedIn)
        // Still logged in, with the new tokens: the next request works.
        await model.refresh()
        #expect(model.lastReport?.outcome == .succeeded)
        #expect(model.phase == .loggedIn)
    }

    @Test func aWrongCurrentPasswordChangesNothing() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await #expect(throws: APIError.http(status: 403, detail: "Your current password is wrong.")) {
            try await model.changePassword(current: "not it", new: "a longer one")
        }
        #expect(server.withState { $0.password } == "password")
        #expect(model.phase == .loggedIn)
    }
}
