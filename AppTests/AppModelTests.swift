import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// The app model against the fake server: the flows the screens drive.
@MainActor
@Suite("AppModel", .serialized)
struct AppModelTests {
    let server = FakeTerminatorServer()
    let model: AppModel

    init() {
        model = AppModel(configuration: .fake(server: server))
    }

    private func count<Model: PersistentModel>(_ type: Model.Type) throws -> Int {
        try model.container.mainContext.fetchCount(FetchDescriptor<Model>())
    }

    @Test func startsLoggedOutWithoutALogin() async {
        await model.start()
        #expect(model.phase == .loggedOut)
    }

    @Test func logsInSyncsAndLogsOut() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(model.phase == .loggedIn)
        #expect(model.serverURL?.absoluteString == "http://localhost:8847")
        #expect(try count(CachedActivity.self) == 4)

        await model.logOut()
        #expect(model.phase == .loggedOut)
        #expect(try count(CachedActivity.self) == 0)
        #expect(server.requests.last == "DELETE devices/current")
    }

    @Test func aWrongPasswordStaysLoggedOut() async {
        await model.start()
        await #expect(throws: APIError.unauthorized) {
            try await model.logIn(server: "localhost:8847", email: "ada@example.com", password: "nope")
        }
        #expect(model.phase == .loggedOut)
    }

    @Test func refusesAnAddressThatIsntHTTP() async {
        await model.start()
        await #expect(throws: APIError.self) {
            try await model.logIn(server: "ftp://example.com", email: "a", password: "b")
        }
    }

    @Test func resetLocalDataDownloadsItAgain() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.resetLocalData()
        #expect(model.phase == .loggedIn)
        #expect(try count(CachedActivity.self) == 4)
    }

    @Test func anExpiredLoginLogsOut() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.withState {
            $0.validAccessToken = nil
            $0.validRefreshToken = nil
        }
        await model.refresh()
        // The session-expired stream is handled on its own task: give it a moment.
        for _ in 0..<50 where model.phase != .loggedOut {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.phase == .loggedOut)
        #expect(model.loginMessage != nil)
    }

    @Test func aRenameFromANotificationIsSent() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 1, "event": "activity.created", "activity_id": activity.id.uuidString, "rename_on_strava": false
        ]]))
        await model.handleNotification(payload, action: PushCategory.renameAction, text: "Hill repeats")
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
    }

    @Test func tappingANotificationOpensTheActivity() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let id = UUID()
        let payload = try #require(PushPayload.from(userInfo: ["terminator": ["v": 1, "activity_id": id.uuidString]]))
        model.selectedTab = .settings
        await model.handleNotification(payload, action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil)
        #expect(model.selectedTab == .activities)
        #expect(model.selectedActivityID == id)
    }
}
