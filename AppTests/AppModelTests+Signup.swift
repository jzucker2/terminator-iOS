import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Signing up in the app (the server's 0.76.0), and invite links (`terminator://signup`).
extension AppModelTests {
    private func invite(server: String = "http://localhost:8847", code: String = FakeTerminatorServer.sampleInviteCode) -> URL {
        var components = URLComponents(string: "terminator://signup")!
        components.queryItems = [.init(name: "v", value: "1"), .init(name: "server", value: server), .init(name: "code", value: code)]
        return components.url!
    }

    @Test func signingUpLogsIn() async throws {
        await model.start()
        model.signupStart = SignupStart(server: "http://localhost:8847")
        try await model.signUp(
            server: "http://localhost:8847", email: " grace@example.com ", password: "a long password", name: "  ",
            inviteCode: ""
        )
        #expect(model.phase == .loggedIn && model.signupStart == nil)
        #expect(server.requests.prefix(2) == ["POST auth/register", "POST auth/device-login"])
        // Trimmed, and an empty name isn't sent.
        #expect(server.withState { $0.accounts["grace@example.com"] } == "a long password")
    }

    @Test func asksWhoMaySignUpOnTheServerTyped() async {
        #expect(await model.signupPolicy(for: "http://localhost:8847") == .open)
        server.withState { $0.signups = .closed }
        #expect(await model.signupPolicy(for: "http://localhost:8847") == .closed)
        #expect(await model.signupPolicy(for: "") == nil)
    }

    @Test func anInviteOpensSignUpWithItsServerAndCode() async {
        await model.start()
        model.loginMessage = "Your login has expired. Log in again."
        await model.open(invite(server: "https://terminator.example.com/"))
        #expect(model.signupStart?.server == "https://terminator.example.com")
        #expect(model.signupStart?.inviteCode == FakeTerminatorServer.sampleInviteCode)
        #expect(model.loginMessage == nil)
    }

    @Test func anInviteThatDoesntReadSaysWhy() async {
        await model.start()
        await model.open(invite(code: ""))
        #expect(model.signupStart == nil && model.loginMessage == "That invite has no code. Ask for a new one.")
    }

    @Test func anInviteWhileLoggedInSaysToLogOutFirst() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.open(invite())
        #expect(model.signupStart == nil)
        #expect(model.noticeTitle == AppModel.inviteTitle && model.notice?.contains("log out first") == true)
    }
}
