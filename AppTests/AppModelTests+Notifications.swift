import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Notifications' switches for each kind, read from the server and changed there.
extension AppModelTests {
    @Test func eachKindOfNotificationIsReadAndSwitchedOnTheServer() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let kinds = try await model.notificationKinds()
        #expect(kinds.allSatisfy { $0.isOn })
        let shoes = kinds.first { $0.kind == .runShoes }
        #expect(shoes?.lastSent != nil)  // the fake server sent one
        let changed = try await model.setNotifications(.yoga, on: false)
        #expect(changed.first { $0.kind == .yoga }?.isOn == false)
        #expect(server.withState { $0.user.notifyYoga } == false)
    }

    @Test func thePostRunStretchIsReadAndChangedOnTheServer() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(try await model.stretchSettings() == StretchSettings(isOn: true, windowHours: 3, lastSent: nil))
        #expect(try await model.setStretch(.stretchWindow(hours: 6)).windowHours == 6)
        let off = try await model.setStretch(.stretch(on: false))
        #expect(off == StretchSettings(isOn: false, windowHours: 6, lastSent: nil))
        #expect(server.withState { $0.user.stretchReminders } == false)
    }

    @Test func aTappedStretchReminderOpensTheRun() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let run = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "event": "activity.stretch", "activity_id": run.id.uuidString, "sport_type": "Run", "missing": ["stretch"]
        ]]))
        await model.handleNotification(payload, action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil)
        #expect(model.selectedTab == .activities)
        #expect(model.selectedActivityID == run.id)
    }
}
