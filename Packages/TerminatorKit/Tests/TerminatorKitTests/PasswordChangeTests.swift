import Foundation
import Testing
@testable import TerminatorKit

/// `POST /users/me/password` (the server's 0.65.0): this login keeps going with the answer's
/// tokens, and the old ones stop working.
@Suite("Changing the password")
struct PasswordChangeTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let api: APIClient

    init() {
        api = APIClient(transport: server, credentials: credentials)
    }

    func logIn() async throws {
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
    }

    @Test func theNewTokensReplaceTheOldOnes() async throws {
        try await logIn()
        let before = try #require(credentials.load())
        try await api.changePassword(current: "password", new: "a longer one")
        let after = try #require(credentials.load())
        #expect(after.accessToken != before.accessToken)
        #expect(after.refreshToken != before.refreshToken)
        #expect(after.deviceID == before.deviceID)  // the same device: notifications keep coming
        #expect(server.withState { $0.validAccessToken } == after.accessToken)
        // Requests go on working, with no refresh needed.
        _ = try await api.send(API.me())
        #expect(!server.requests.contains("POST auth/refresh"))
        #expect(server.requests.filter { $0 == "POST users/me/password" }.count == 1)
    }

    @Test func aWrongCurrentPasswordIsRefusedAndChangesNothing() async throws {
        try await logIn()
        let before = try #require(credentials.load())
        await #expect(throws: APIError.http(status: 403, detail: "Wrong password")) {
            try await api.changePassword(current: "not it", new: "a longer one")
        }
        #expect(credentials.load() == before)
        #expect(server.withState { $0.password } == "password")
    }

    @Test func aNewPasswordTheServerRefusesChangesNothing() async throws {
        try await logIn()
        await #expect(throws: APIError.http(status: 422, detail: "String should have at least 8 characters")) {
            try await api.changePassword(current: "password", new: "short")
        }
        #expect(server.withState { $0.password } == "password")
    }

    @Test func offlineItIsntSentAndNotQueued() async throws {
        try await logIn()
        server.isOffline = true
        await #expect(throws: APIError.self) {
            try await api.changePassword(current: "password", new: "a longer one")
        }
        server.isOffline = false
        #expect(!server.requests.contains("POST users/me/password"))
        #expect(server.withState { $0.password } == "password")
    }

    @Test func theRulesAreTheServers() {
        #expect(PasswordRules.problem(current: "old", new: "seven77", confirmation: "seven77")
            == "The new password needs at least 8 characters.")
        let long = String(repeating: "a", count: 129)
        #expect(PasswordRules.problem(current: "old", new: long, confirmation: long)
            == "The new password can have at most 128 characters.")
        #expect(PasswordRules.problem(current: "old", new: "eight888", confirmation: "eight889")
            == "The two new passwords don't match.")
        #expect(PasswordRules.problem(current: "eight888", new: "eight888", confirmation: "eight888")
            == "The new password is the same as the current one.")
        #expect(PasswordRules.problem(current: "old", new: "eight888", confirmation: "eight888") == nil)
        // Counted as the server counts: an emoji of several scalars is several characters.
        let family = "👨‍👩‍👧"  // one character on screen, five scalars
        #expect(PasswordRules.problem(current: "old", new: family + "abc", confirmation: family + "abc") == nil)
    }
}
