import Foundation
import Testing
@testable import TerminatorKit

@Suite("APIClient: logging in, refreshing, logging out")
struct APIClientTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let serverURL = URL(string: "http://localhost:8847")!

    var client: APIClient { APIClient(transport: server, credentials: credentials) }
    var device: DeviceInfo { DeviceInfo(name: "Test iPhone", appVersion: "1.0", pushSandbox: true) }

    @Test func logsInAsADeviceAndKeepsTheLogin() async throws {
        let login = try await client.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        #expect(login.deviceID != nil)
        #expect(credentials.load() == login)
        #expect(server.requests == ["POST auth/device-login"])
    }

    @Test func aLoginSentAgainGetsTheSameDeviceBack() async throws {
        var install = device
        install.clientID = "6F1C2B9E-0A4D-4E7B-8C3F-5D2A9B1E7C40"
        let first = try await client.logIn(server: serverURL, email: "ada@example.com", password: "password", device: install)
        // As if the first answer was lost, and the app logged in again (pairing goes the same way).
        let again = try await client.logIn(server: serverURL, email: "ada@example.com", password: "password", device: install)
        #expect(again.deviceID == first.deviceID)
        #expect(server.withState { $0.devices.count } == 1)
        let body = try #require(String(data: JSONCoding.makeEncoder().encode(install), encoding: .utf8))
        #expect(body.contains(#""client_id":"6F1C2B9E-0A4D-4E7B-8C3F-5D2A9B1E7C40""#))
    }

    @Test func aSampleSaysWhichSportAndIsRefusedWithoutOne() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let body = API.testPush(sample: .run).body.flatMap { String(data: $0, encoding: .utf8) }
        #expect(body == #"{"kind":"run"}"#)
        #expect(API.testPush().body == nil)  // the plain test: no body
        _ = try await api.send(API.testPush(sample: .yoga))
        #expect(server.withState { $0.samplesSent } == ["yoga"])
        server.withState { $0.activities.removeAll { $0.sportType == "Yoga" } }
        await #expect(throws: APIError.http(status: 404, detail: "No yoga to send a sample of.")) {
            try await api.send(API.testPush(sample: .yoga))
        }
    }

    @Test func eachKindOfNotificationHasItsSwitchAndLastTime() async throws {
        let json = """
        {"id": "7c9e6679-7425-40de-944b-e07fc1f90ae7", "email": "ada@example.com", "full_name": null, "units": "metric",
         "week_start": "monday", "time_format": "24h", "notify_new_activities": true, "notify_always": false,
         "daily_step_goal": null, "notify_run_shoes": false, "notify_run_rename": true, "notify_workout": true,
         "notify_yoga": true, "run_shoes_notified_at": "2026-12-14T15:42:00.123456Z", "run_rename_notified_at": null,
         "workout_notified_at": null, "yoga_notified_at": null}
        """
        let user = try JSONCoding.makeDecoder().decode(UserDTO.self, from: Data(json.utf8))
        let kinds = try #require(user.notificationKinds)
        #expect(kinds.map(\.kind) == NotificationKind.allCases)
        #expect(kinds.map(\.isOn) == [false, true, true, true])
        #expect(kinds[0].lastSent == ServerDate.parse("2026-12-14T15:42:00.123456Z"))
        #expect(kinds[1].lastSent == nil)  // never sent

        // A server older than 0.51.0 sends none of them: no switches, and nothing breaks.
        let older = json.replacingOccurrences(of: #""notify_run_shoes": false"#, with: #""x": 0"#)
        #expect(try JSONCoding.makeDecoder().decode(UserDTO.self, from: Data(older.utf8)).notificationKinds == nil)

        // Turning one off sends only it.
        let body = try JSONCoding.makeEncoder().encode(PreferencesUpdate.notifications(.workout, on: false))
        #expect(String(data: body, encoding: .utf8) == #"{"notify_workout":false}"#)
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let changed = try await api.send(API.updatePreferences(.notifications(.runShoes, on: false)))
        #expect(changed.notificationKinds?.first { $0.kind == .runShoes }?.isOn == false)
        #expect(changed.notificationKinds?.first { $0.kind == .runRename }?.isOn == true)  // the rest stay
    }

    @Test func aSamplesButtonIsADryRunThatChangesNothing() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let activity = try #require(server.withState { $0.activities.first })
        let json = ServerPayloadTests.runShoes
            .replacingOccurrences(of: ServerPayloadTests.activityID.uuidString.lowercased(), with: activity.id.uuidString.lowercased())
            .replacingOccurrences(of: #""terminator": {"#, with: #""terminator": {"sample": true, "#)
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let userInfo = try #require(object as? [AnyHashable: Any])
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.activityID == activity.id)

        // The server answers with what it would be, and the run stays as it was.
        let renamed = await SampleTry.run(.rename("Hill repeats"), activityID: activity.id, payload: payload, api: api)
        #expect(renamed == "The server would rename it to “Hill repeats”. Nothing changed: it was a sample.")
        #expect(server.withState { $0.activities.first { $0.id == activity.id } } == activity)
        #expect(server.withState { $0.dryRuns } == 1)

        // A refusal says the server's detail; shoes that aren't the user's are refused.
        let refused = await SampleTry.run(.shoes(gearID: "g67890"), activityID: activity.id, payload: payload, api: api)
        #expect(refused == "The server would refuse it: That isn't one of your shoes or bikes. Nothing changed: it was a sample.")

        // A server older than 0.51.0 would ignore dry_run and make the change: it's sent nothing.
        server.withState { $0.serverVersion = "0.49.0" }
        let old = await SampleTry.run(.rename("Hill repeats"), activityID: activity.id, payload: payload, api: api)
        #expect(old == "This would rename it to “Hill repeats”. Nothing changed: it was a sample.")
        #expect(server.withState { $0.activities.first { $0.id == activity.id } } == activity)
        #expect(SampleTry.serverDoesDryRuns("0.51.0") && SampleTry.serverDoesDryRuns("0.100.2"))
        #expect(!SampleTry.serverDoesDryRuns("0.50.9") && !SampleTry.serverDoesDryRuns(nil))

        // The version check failing isn't the server refusing the button, which wasn't sent.
        server.withState { $0.serverVersion = "0.51.0"; $0.versionIsDown = true }
        let down = await SampleTry.run(.rename("Hill repeats"), activityID: activity.id, payload: payload, api: api)
        #expect(down?.hasPrefix("Couldn't ask the server:") == true)
        #expect(server.withState { $0.dryRuns } == 1)  // still only the first
        server.withState { $0.versionIsDown = false }

        // Offline, it says it couldn't ask.
        server.isOffline = true
        let offline = await SampleTry.run(.rename("Hill repeats"), activityID: activity.id, payload: payload, api: api)
        #expect(offline?.hasPrefix("Couldn't ask the server:") == true)
        #expect(server.withState { $0.activities.first { $0.id == activity.id } } == activity)
    }

    @Test func wrongPasswordIsAnHTTPErrorWithTheServersMessage() async throws {
        await #expect(throws: APIError.unauthorized) {
            try await client.logIn(server: serverURL, email: "ada@example.com", password: "nope", device: device)
        }
        #expect(credentials.load() == nil)
    }

    @Test func readsTheServersVersionOutsideTheAPI() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let version = try await api.send(API.serverVersion())
        #expect(version.version == "0.51.0")
        #expect(server.requests.last == "GET /version")
        let request = try APIClient.makeRequest(API.serverVersion(), server: serverURL, token: nil)
        #expect(request.url?.absoluteString == "http://localhost:8847/version")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.timeoutInterval == 5)  // About and bug reports don't wait long for it
        #expect(try APIClient.makeRequest(API.me(), server: serverURL, token: nil).timeoutInterval == 30)
    }

    @Test func asksAnyServerForWhatNeedsNoLogin() async throws {
        let api = client  // not logged in
        let version = try await api.send(API.serverVersion(), to: serverURL)
        #expect(version.version == "0.51.0")
        await #expect(throws: APIError.notLoggedIn) {
            try await api.send(API.me(), to: serverURL)  // needs a login: refused, never sent
        }
        #expect(server.requests == ["GET /version"])
    }

    @Test func refreshesAnExpiredAccessTokenOnceAndRetries() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.expireAccessToken()

        async let first = api.send(API.me())
        async let second = api.send(API.measurements(limit: 10))
        _ = try await (first, second)

        let refreshes = server.requests.filter { $0 == "POST auth/refresh" }
        #expect(refreshes.count == 1)
        #expect(credentials.load()?.accessToken == server.withState { $0.validAccessToken })
    }

    @Test func aRefreshFinishingAfterLogOutDoesntBringTheLoginBack() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.expireAccessToken()
        server.gate.hold("POST auth/refresh")
        let request = Task { try await api.send(API.me()) }
        await server.gate.arrival(of: "POST auth/refresh")  // the refresh is out
        credentials.clear()  // as logging out does, without waiting for the server
        server.gate.release("POST auth/refresh")
        _ = try? await request.value
        #expect(credentials.load() == nil)
    }

    @Test func aRefreshFinishingAfterANewLoginKeepsTheNewOne() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.expireAccessToken()
        server.gate.hold("POST auth/refresh")
        let request = Task { try await api.send(API.me()) }
        await server.gate.arrival(of: "POST auth/refresh")  // the refresh is out
        let newer = Credentials(
            serverURL: serverURL, email: "grace@example.com", accessToken: "new-access", refreshToken: "new-refresh", deviceID: nil
        )
        try credentials.save(newer)
        server.gate.release("POST auth/refresh")
        _ = try? await request.value
        #expect(credentials.load() == newer)
    }

    @Test func aRefusedRefreshLogsOutAndSaysSo() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.withState {
            $0.validAccessToken = nil
            $0.validRefreshToken = nil
        }
        await #expect(throws: APIError.unauthorized) { try await api.send(API.me()) }
        #expect(credentials.load() == nil)

        var iterator = api.sessionExpired.makeAsyncIterator()
        let expired: Void? = await iterator.next()
        #expect(expired != nil)
    }

    @Test func offlineIsReportedAsOfflineAndKeepsTheLogin() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.isOffline = true
        await #expect(throws: APIError.offline("The fake server is offline.")) { try await api.send(API.me()) }
        #expect(credentials.load() != nil)
    }

    @Test func logOutRemovesTheDeviceAndForgetsTheLogin() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        await api.logOut()
        #expect(credentials.load() == nil)
        #expect(server.requests.last == "DELETE devices/current")
    }

    @Test func logOutWorksOffline() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.isOffline = true
        await api.logOut()
        #expect(credentials.load() == nil)
    }

    @Test func buildsRequestsUnderTheAPIPrefix() throws {
        let request = try APIClient.makeRequest(
            API.activities(limit: 20, offset: 40), server: URL(string: "https://example.com/terminator")!, token: "abc"
        )
        #expect(request.url?.absoluteString == "https://example.com/terminator/api/v1/activities?limit=20&offset=40")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(request.httpMethod == "GET")
    }

    @Test("Which errors are worth retrying", arguments: [
        (APIError.offline("x"), true), (.http(status: 503, detail: nil), true), (.http(status: 429, detail: nil), true),
        (.http(status: 422, detail: nil), false), (.http(status: 403, detail: nil), false), (.unauthorized, false)
    ])
    func retryability(error: APIError, retryable: Bool) {
        #expect(error.isRetryable == retryable)
    }
}

@Suite("APIClient: ending logins")
struct APIClientAccountTests {
    @Test func logOutEverywhereEndsTheLogin() async throws {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let api = APIClient(transport: server, credentials: credentials)
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        try await api.logOutEverywhere()
        #expect(credentials.load() == nil)
        #expect(server.withState { $0.validRefreshToken } == nil)
    }

    @Test func deleteAccountNeedsThePassword() async throws {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let api = APIClient(transport: server, credentials: credentials)
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        await #expect(throws: APIError.http(status: 403, detail: "Wrong password")) {
            try await api.deleteAccount(password: "wrong")
        }
        #expect(credentials.load() != nil)
        try await api.deleteAccount(password: "password")
        #expect(credentials.load() == nil)
        #expect(server.withState { $0.activities.isEmpty })
    }
}
