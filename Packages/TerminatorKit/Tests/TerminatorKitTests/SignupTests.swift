import Foundation
import Synchronization
import Testing
@testable import TerminatorKit

/// Signing up in the app (the server's 0.76.0, `docs/accounts.md`, "Signing up in the app"): it
/// asks whether the server takes sign-ups, signs up, then logs in as usual.
@Suite("Signing up")
struct SignupTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let serverURL = URL(string: "http://localhost:8847")!
    let device = DeviceInfo(name: "Test iPhone", appVersion: "1.0", pushSandbox: true)

    var client: APIClient { APIClient(transport: server, credentials: credentials) }

    func signUp(
        _ client: APIClient? = nil, email: String = "grace@example.com", password: String = "a long password",
        code: String? = nil
    ) async throws -> Credentials {
        try await (client ?? self.client).signUp(
            server: serverURL, SignupDetails(email: email, password: password, fullName: "Grace", inviteCode: code),
            device: device
        )
    }

    @Test func asksWhoMaySignUp() async throws {
        #expect(try await client.signupPolicy(server: serverURL) == .open)
        server.withState { $0.signups = .invite }
        #expect(try await client.signupPolicy(server: serverURL) == .invite)
        server.withState { $0.signups = .closed }
        #expect(try await client.signupPolicy(server: serverURL) == .closed)
    }

    @Test func aServerOlderThanSignUpsDoesntSay() async throws {
        server.withState { $0.signups = nil }
        #expect(try await client.signupPolicy(server: serverURL) == nil)
    }

    @Test func signsUpThenLogsIn() async throws {
        let login = try await signUp()
        #expect(login.email == "grace@example.com")
        #expect(credentials.load() == login)
        #expect(server.requests == ["POST auth/register", "POST auth/device-login"])
        let sent = try #require(server.withState { $0.accounts["grace@example.com"] })
        #expect(sent == "a long password")
    }

    @Test func sendsTheNameAndCodeOnlyWhenGiven() throws {
        let bare = SignupDetails(email: "grace@example.com", password: "a long password")
        let body = try #require(String(data: JSONCoding.makeEncoder().encode(bare), encoding: .utf8))
        #expect(!body.contains("full_name") && !body.contains("invite_code"))
        let full = SignupDetails(email: "grace@example.com", password: "a long password", fullName: "Grace", inviteCode: "inv_x")
        let text = try #require(String(data: JSONCoding.makeEncoder().encode(full), encoding: .utf8))
        #expect(text.contains(#""full_name":"Grace""#) && text.contains(#""invite_code":"inv_x""#))
    }

    @Test func anInviteOnlyServerNeedsItsCodeOnce() async throws {
        server.withState { $0.signups = .invite }
        await #expect(throws: APIError.http(status: 403, detail: "Sign-ups need an invite code. Ask an admin for one.")) {
            try await signUp()
        }
        _ = try await signUp(code: FakeTerminatorServer.sampleInviteCode)
        await #expect(throws: APIError.http(status: 403, detail: "That invite code isn't valid, or was already used.")) {
            try await signUp(APIClient(transport: server, credentials: InMemoryCredentialStore()),
                             email: "late@example.com", code: FakeTerminatorServer.sampleInviteCode)
        }
    }

    @Test func aClosedServerRefuses() async throws {
        server.withState { $0.signups = .closed }
        await #expect(throws: APIError.http(status: 403, detail: "Sign-ups are closed. Ask an admin for an account.")) {
            try await signUp()
        }
        #expect(credentials.load() == nil)
    }

    @Test func aShortPasswordSaysSo() async throws {
        await #expect(throws: APIError.http(status: 422, detail: "String should have at least 8 characters")) {
            try await signUp(password: "short")
        }
    }

    @Test func tooManySignUpsSaysToWait() async throws {
        server.withState { $0.signupsLimited = true }
        let error = await #expect(throws: APIError.self) { try await signUp() }
        #expect(error?.errorDescription?.hasPrefix("Too many sign-ups") == true)
    }

    @Test func sentAgainAfterALostAnswerMakesOneAccountAndLogsIn() async throws {
        _ = try await signUp(APIClient(transport: server, credentials: InMemoryCredentialStore()))
        // As if that answer was lost and the user tapped again: the email is taken now (409),
        // and logging in with the same email and password finishes it.
        let login = try await signUp()
        #expect(login.email == "grace@example.com")
        #expect(server.withState { $0.accounts.count } == 1)
    }

    @Test func anInviteUsedByALostAnswerStillFinishes() async throws {
        server.withState { $0.signups = .invite }
        let code = FakeTerminatorServer.sampleInviteCode
        _ = try await signUp(APIClient(transport: server, credentials: InMemoryCredentialStore()), code: code)
        // The code is used up now, but the email is checked first: a 409, then the login.
        let login = try await signUp(code: code)
        #expect(login.email == "grace@example.com")
        #expect(server.withState { $0.accounts.count } == 1)
    }

    @Test func anAnswerLostOnTheWayIsSentAgainAtOnce() async throws {
        let losing = LosingTransport(server: server)
        let login = try await APIClient(transport: losing, credentials: credentials).signUp(
            server: serverURL, SignupDetails(email: "grace@example.com", password: "a long password"), device: device
        )
        #expect(login.email == "grace@example.com")
        #expect(server.requests == ["POST auth/register", "POST auth/register", "POST auth/device-login"])
        #expect(server.withState { $0.accounts.count } == 1)
    }

    @Test func anEmailWithAnotherAccountSaysSo() async throws {
        // The sample user's email, whose password isn't this one.
        let taken = server.withState { $0.user.email }
        await #expect(throws: SignupError.emailTaken) { try await signUp(email: taken) }
        #expect(credentials.load() == nil)
    }
}

/// Lets the first sign-up reach the server, then loses its answer, as a dropped connection does.
private final class LosingTransport: HTTPTransport {
    let server: FakeTerminatorServer
    private let lost = Mutex(false)

    init(server: FakeTerminatorServer) {
        self.server = server
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = try await server.send(request)
        let losesIt = request.url?.path().hasSuffix("auth/register") == true
            && lost.withLock { lost in defer { lost = true }; return !lost }
        if losesIt { throw APIError.offline("The network connection was lost.") }
        return answer
    }
}
