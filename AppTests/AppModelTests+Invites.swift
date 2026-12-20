import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Invite someone's invite, kept on the model: it shows when the admin comes back to
/// the screen, two taps make one, and another login starts afresh.
extension AppModelTests {
    private func loggedInAsAdmin() async throws {
        server.withState { $0.user.isSuperuser = true }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
    }

    @Test func anInviteMadeIsKeptForTheScreen() async throws {
        try await loggedInAsAdmin()
        await model.makeInvite()
        let made = try #require(model.invite.made)
        #expect(server.withState { $0.invites.count } == 1)
        #expect(!model.invite.making && model.invite.error == nil)
        // The next one is another invite.
        await model.makeInvite()
        #expect(model.invite.made != made)
        #expect(server.withState { $0.invites.count } == 2)
    }

    @Test func twoTapsAtOnceMakeOne() async throws {
        try await loggedInAsAdmin()
        async let first: Void = model.makeInvite()
        async let second: Void = model.makeInvite()
        _ = await (first, second)
        // One request, not two that the server matched by their id.
        #expect(server.requests.filter { $0 == "POST admin/invites" }.count == 1)
        #expect(server.withState { $0.invites.count } == 1)
        #expect(model.invite.made != nil)
    }

    @Test func aRefusalSaysSoAndAnotherLoginStartsAfresh() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.makeInvite()
        #expect(model.invite.error == "Requires a superuser")
        #expect(model.invite.made == nil)
        await model.logOut()
        try await loggedInAsAdmin()
        #expect(model.invite.error == nil)
    }
}
