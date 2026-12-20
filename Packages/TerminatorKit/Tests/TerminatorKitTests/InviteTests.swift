import Foundation
import Testing
@testable import TerminatorKit

/// Making an invite from the app (`POST /admin/invites`, the server's superusers only): its code
/// and link, shown once, and the same invite for the same `client_id` (the server's 0.82.0).
@Suite("Invites made in the app")
struct InviteTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let serverURL = URL(string: "http://localhost:8847")!

    func loggedIn() async throws -> APIClient {
        let client = APIClient(transport: server, credentials: credentials)
        try await client.logIn(
            server: serverURL, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        return client
    }

    @Test func anAdminsInviteSignsSomeoneUpOnce() async throws {
        server.withState { $0.user.isSuperuser = true; $0.signups = .invite }
        let invite = try await loggedIn().createInvite(clientID: UUID())

        // The link opens sign-up on this server with the code that the answer shows.
        let link = try SignupLink(url: invite.link)
        #expect(link.server == serverURL)
        #expect(link.code == invite.code)
        #expect(invite.expiresAt > .now + 6 * 86_400)

        let newcomer = APIClient(transport: server, credentials: InMemoryCredentialStore())
        let details = SignupDetails(email: "grace@example.com", password: "a long password", inviteCode: invite.code)
        let device = DeviceInfo(name: "Grace's iPhone", appVersion: "1", pushSandbox: true)
        _ = try await newcomer.signUp(server: serverURL, details, device: device)
        // A code works once.
        var again = details
        again.email = "linus@example.com"
        await #expect(throws: APIError.http(status: 403, detail: "That invite code isn't valid, or was already used.")) {
            try await newcomer.signUp(server: serverURL, again, device: device)
        }
    }

    @Test func onlyAnAdminMayInvite() async throws {
        let client = try await loggedIn()
        await #expect(throws: APIError.http(status: 403, detail: "Requires a superuser")) {
            try await client.createInvite(clientID: UUID())
        }
        #expect(server.withState { $0.invites.count } == 0)
    }

    /// As the server's `InviteCreated` answers it: what the app doesn't read is ignored, and the
    /// body asks for the server's defaults.
    @Test func readsTheServersAnswer() throws {
        let json = #"""
        {"id":"6f1c2a4e-1111-4222-8333-944455556666","note":null,"created_at":"2026-12-19T10:00:00.123456Z",
         "expires_at":"2026-12-26T10:00:00.123456Z","used_at":null,"used_by_email":null,
         "code":"inv_bm90LWEtcmVhbC1jb2RlLTI",
         "link":"terminator://signup?v=1&server=https%3A%2F%2Fterminator.example.com&code=inv_bm90LWEtcmVhbC1jb2RlLTI"}
        """#
        let invite = try JSONCoding.makeDecoder().decode(CreatedInvite.self, from: Data(json.utf8))
        #expect(invite.code == "inv_bm90LWEtcmVhbC1jb2RlLTI")
        #expect(try SignupLink(url: invite.link).server == URL(string: "https://terminator.example.com"))
        #expect(invite.expiresAt == ServerDate.parse("2026-12-26T10:00:00.123456Z"))
        let body = try JSONSerialization.jsonObject(with: #require(API.createInvite(clientID: "an id").body)) as? [String: String]
        #expect(body == ["client_id": "an id"])  // and the server's defaults for the rest
    }

    /// The server's 0.82.0: an answer lost on the way is sent again with the same id, and the
    /// server answers the invite it made, so there's one, and its code is shown.
    @Test func anAnswerLostOnTheWayGetsTheSameInvite() async throws {
        server.withState { $0.user.isSuperuser = true }
        _ = try await loggedIn()
        let losing = APIClient(transport: LosingTransport(server: server, path: "admin/invites"), credentials: credentials)
        let invite = try await losing.createInvite(clientID: UUID())
        #expect(server.withState { $0.invites.count } == 1)
        #expect(server.withState { $0.inviteCodes.contains(invite.code) })
        #expect(server.requests.filter { $0 == "POST admin/invites" }.count == 2)
    }

    @Test func anotherIDIsAnotherInvite() async throws {
        server.withState { $0.user.isSuperuser = true }
        let client = try await loggedIn()
        let id = UUID()
        let first = try await client.createInvite(clientID: id)
        #expect(try await client.createInvite(clientID: id) == first)
        #expect(try await client.createInvite(clientID: UUID()) != first)
        #expect(server.withState { $0.invites.count } == 2)
    }
}
