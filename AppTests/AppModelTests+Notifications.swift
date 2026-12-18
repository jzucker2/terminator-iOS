import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Notifications' switches and the post-run stretch: the cached profile's, changed
/// offline through the outbox (0.22.0).
extension AppModelTests {
    private func cachedProfile() throws -> CachedProfile? {
        try model.container.mainContext.fetch(FetchDescriptor<CachedProfile>()).first
    }

    @Test func eachKindOfNotificationIsCachedAndSwitchedThroughTheOutbox() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let kinds = try #require(try cachedProfile()?.notificationKinds)
        #expect(kinds.allSatisfy { $0.isOn })
        #expect(try cachedProfile()?.notifyRunAlways == false)  // off until turned on
        #expect(kinds.first { $0.kind == .runShoes }?.lastSent != nil)  // the fake server sent one
        server.isOffline = true
        try await model.setPreferences(.notifications(.yoga, on: false))
        try await model.setPreferences(.everyRun(true))
        #expect(try cachedProfile()?.notificationKinds?.first { $0.kind == .yoga }?.isOn == false)  // at once
        #expect(try cachedProfile()?.notifyRunAlways == true)
        server.isOffline = false
        await model.refresh()
        #expect(server.withState { $0.user.notifyYoga } == false)
        #expect(server.withState { $0.user.notifyRunAlways })
        #expect(try cachedProfile()?.syncState == .synced)
    }

    @Test func thePostRunStretchIsCachedAndChangedThroughTheOutbox() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        #expect(try cachedProfile()?.stretch == StretchSettings(isOn: true, windowHours: 3, lastSent: nil))
        server.isOffline = true
        try await model.setPreferences(.stretchWindow(hours: 6))
        try await model.setPreferences(.stretch(on: false))
        #expect(try cachedProfile()?.stretch == StretchSettings(isOn: false, windowHours: 6, lastSent: nil))
        server.isOffline = false
        await model.refresh()
        #expect(server.withState { ($0.user.stretchReminders, $0.user.stretchWindowHours) } == (false, 6))
    }

    @Test func anActivitysNotificationsSentAgainAreKeptByActivityAndNotSentTwice() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.withState { $0.devices[0].hasPushToken = true }
        let (run, yoga) = server.withState { state in
            (state.activities.first { $0.sportType == "Run" }!.id, state.activities.first { $0.sportType == "Yoga" }!.id)
        }
        let route = "POST activities/\(run.uuidString.lowercased())/notify"
        server.gate.hold(route)
        let sending = Task { await model.sendNotificationsAgain(run) }
        await server.gate.arrival(of: route)
        // On its way, whatever page shows it: a second tap sends nothing, and the other activity is untouched.
        #expect(model.notifyAgain[run]?.sending == true)
        #expect(model.notifyAgain[yoga] == nil)
        await model.sendNotificationsAgain(run)
        server.gate.release(route)
        await sending.value
        #expect(server.withState { $0.notifiedAgain } == [run])
        #expect(model.notifyAgain[run]
            == ActivityRequestState(sending: false, message: "Sent to your phones: they should arrive in a moment."))

        // A refusal is shown in the server's words, and logging out forgets them all.
        server.withState { $0.sendsNotifications = false }
        await model.sendNotificationsAgain(yoga)
        #expect(model.notifyAgain[yoga]?.message == "This server isn't sending notifications.")
        await model.logOut()
        #expect(model.notifyAgain.isEmpty)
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

    /// The server's 0.68.0's two: switched offline like the others, the hour too.
    @Test func aSyncFinishingAndTheCheckInReminderAreSwitchedThroughTheOutbox() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        #expect(try cachedProfile()?.notifySyncDone == false)  // off until turned on, as the server starts them
        #expect(try cachedProfile()?.checkInReminderHour == 19)
        server.isOffline = true
        try await model.setPreferences(.syncDone(true))
        try await model.setPreferences(.checkInReminders(true))
        try await model.setPreferences(.checkInReminder(hour: 7))
        #expect(try cachedProfile()?.notifySyncDone == true)  // at once
        #expect(try cachedProfile()?.checkInReminderHour == 7)
        server.isOffline = false
        await model.refresh()
        #expect(server.withState { $0.user.notifySyncDone })
        #expect(server.withState { $0.user.checkInReminders })
        #expect(server.withState { $0.user.checkInReminderHour } == 7)
    }

    @Test func aTappedCheckInReminderOpensItsInjuryOrTheList() async throws {
        await model.start()
        model.showsSettings = true
        let stack = model.profileStackID
        let one = UUID()
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "event": "injury.check_in", "day": "2026-12-07", "injury_ids": [one.uuidString]
        ]]))
        await model.handleNotification(payload, action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil)
        #expect(model.selectedTab == .profile)
        #expect(model.openedInjuryID == one)
        #expect(!model.showsSettings)
        #expect(model.profileStackID != stack)  // from Profile's root

        // Settings opened then (from Home's refused changes) closes the injury's page.
        model.openSettings()
        #expect(model.openedInjuryID == nil)
        #expect(model.showsSettings)

        // Two: the list on Profile, rather than one of them.
        let two = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "event": "injury.check_in", "day": "2026-12-07", "injury_ids": [UUID().uuidString, UUID().uuidString]
        ]]))
        await model.handleNotification(two, action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil)
        #expect(model.selectedTab == .profile)
        #expect(model.openedInjuryID == nil)
    }

    @Test func aTappedSyncFinishingOpensActivities() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        model.selectedActivityID = UUID()
        let before = server.requests.count
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "event": "sync.done", "full": true, "new_activities": 12
        ]]))
        await model.handleNotification(payload, action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil)
        #expect(model.selectedTab == .activities)
        #expect(model.selectedActivityID == nil)  // the list, where the new ones are
        // And pulls what the sync brought: tapped while the app was open, nothing else would.
        #expect(server.requests.dropFirst(before).contains { $0.hasPrefix("GET changes") })
    }
}
