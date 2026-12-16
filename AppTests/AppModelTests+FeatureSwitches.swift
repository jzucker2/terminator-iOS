import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// The feature switches: the server's, the phone's own, and Home seeing them change.
extension AppModelTests {
    @Test func theServersSwitchesApplyUntilThePhoneSetsItsOwn() async throws {
        defer {
            FeatureFlag.notificationActions.clearPhoneSetting()
            FeatureFlag.forgetServer()
        }
        server.withState { $0.clientFeatures?.notificationActions = false }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(!FeatureFlag.notificationActions.isEnabled())
        #expect(FeatureFlag.notificationActions.source() == .server)

        // Off from the server: a notification's rename is ignored.
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "activity_id": activity.id.uuidString, "rename_on_strava": false
        ]]))
        await model.handleNotification(payload, action: PushCategory.renameAction, text: "Hill repeats")
        #expect(!server.requests.contains { $0.hasSuffix("/rename") })

        // The phone's own setting wins, and clearing it goes back to the server's.
        FeatureFlag.notificationActions.set(true)
        #expect(FeatureFlag.notificationActions.isEnabled())
        FeatureFlag.notificationActions.clearPhoneSetting()
        #expect(!FeatureFlag.notificationActions.isEnabled())

        // Logging out forgets the server's: the next one may say otherwise.
        await model.logOut()
        #expect(FeatureFlag.notificationActions.source() == .appDefault)
        #expect(FeatureFlag.notificationActions.isEnabled())
    }

    @Test func homeSeesHealthSyncSwitchedOffAndOn() async throws {
        // Home reads the model's copy, since SwiftUI doesn't watch UserDefaults.
        defer {
            FeatureFlag.healthSync.clearPhoneSetting()
            FeatureFlag.forgetServer()
        }
        server.withState { $0.clientFeatures?.healthSync = false }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(!model.isHealthSyncEnabled)  // from the server's config

        FeatureFlag.healthSync.set(true)  // Settings › Developer
        model.applyFeatureSwitches()
        #expect(model.isHealthSyncEnabled)
    }

    @Test func theServersSwitchesHoldWhileItCantBeReached() async throws {
        defer { FeatureFlag.forgetServer() }
        server.withState { $0.clientFeatures?.healthSync = false }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(!FeatureFlag.healthSync.isEnabled())

        server.withState { $0.clientFeatures?.healthSync = true }
        server.isOffline = true
        await model.refresh()
        #expect(!FeatureFlag.healthSync.isEnabled())  // what it said last

        server.isOffline = false
        await model.refresh()
        #expect(FeatureFlag.healthSync.isEnabled())
    }
}
