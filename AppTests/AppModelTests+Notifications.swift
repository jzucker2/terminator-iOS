import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Notifications' switches for each kind, read from the server and changed there.
extension AppModelTests {
    @Test func eachKindOfNotificationIsReadAndSwitchedOnTheServer() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let switches = try await model.notificationSwitches()
        let kinds = switches.kinds
        #expect(kinds.allSatisfy { $0.isOn })
        #expect(!switches.everyRun)  // off until turned on
        let shoes = kinds.first { $0.kind == .runShoes }
        #expect(shoes?.lastSent != nil)  // the fake server sent one
        let changed = try await model.setNotifications(.yoga, on: false)
        #expect(changed.first { $0.kind == .yoga }?.isOn == false)
        #expect(server.withState { $0.user.notifyYoga } == false)
        #expect(try await model.setNotifyEveryRun(true))
        #expect(server.withState { $0.user.notifyRunAlways })
        #expect(try await model.notificationSwitches().everyRun)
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

    // Settings left while a switch saves and opened again: its read waits for the save, so it
    // shows what was saved, not what was there before. One test each: the gate remembers arrivals.

    @Test func readingForEveryRunWaitsForItsSave() async throws {
        let read = try await readWhileSaving(save: { try await $0.setNotifyEveryRun(true) }, read: { try await $0.notificationSwitches() })
        #expect(read.everyRun)
    }

    @Test func readingTheKindsWaitsForASave() async throws {
        let read = try await readWhileSaving(
            save: { try await $0.setNotifications(.yoga, on: false) }, read: { try await $0.notificationSwitches() }
        )
        #expect(read.kinds.first { $0.kind == .yoga }?.isOn == false)
    }

    @Test func readingTheStretchWaitsForItsSave() async throws {
        let read = try await readWhileSaving(
            save: { try await $0.setStretch(.stretch(on: false)) }, read: { try await $0.stretchSettings() }
        )
        #expect(!read.isOn)
    }

    /// A read waiting for one save also waits for another started meanwhile.
    @Test func aReadWaitsForASaveStartedWhileItWaited() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "PATCH users/me/preferences"
        server.gate.hold(route)
        let model = model
        let first = Task { try await model.setNotifyEveryRun(true) }
        await server.gate.arrival(of: route)
        let reading = Task { try await model.notificationSwitches() }
        for _ in 0..<100 { await Task.yield() }  // the read is waiting for the first save
        let second = Task { try await model.setNotifications(.yoga, on: false) }
        for _ in 0..<100 { await Task.yield() }
        // The first save goes; the second is held when it gets there, while the read, without
        // waiting for it too, would be answered now.
        server.gate.release(route)
        server.gate.hold(route)
        _ = try await first.value
        for _ in 0..<100 { await Task.yield() }
        server.gate.release(route)
        _ = try await second.value
        let read = try await reading.value
        #expect(read.everyRun)
        #expect(read.kinds.first { $0.kind == .yoga }?.isOn == false)
    }

    /// A save still waiting for another when its login ends is never sent, not with the next
    /// login either.
    @Test func aSaveStillWaitingWhenLoggingOutIsDropped() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "PATCH users/me/preferences"
        server.gate.hold(route)
        let model = model
        let first = Task { try await model.setNotifyEveryRun(true) }
        await server.gate.arrival(of: route)
        let waiting = Task { try await model.setNotifications(.yoga, on: false) }
        for _ in 0..<100 { await Task.yield() }  // queued behind the first
        await model.logOut()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.gate.release(route)
        _ = try? await first.value
        await #expect(throws: APIError.notLoggedIn) { try await waiting.value }
        #expect(server.withState { $0.user.notifyYoga })
    }

    /// Holds `save` at the server, starts `read` meanwhile, then lets the save go.
    private func readWhileSaving<Saved: Sendable, Read: Sendable>(
        save: @escaping @MainActor (AppModel) async throws -> Saved, read: @escaping @MainActor (AppModel) async throws -> Read
    ) async throws -> Read {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "PATCH users/me/preferences"
        server.gate.hold(route)
        let model = model
        let saving = Task { try await save(model) }
        await server.gate.arrival(of: route)
        let reading = Task { try await read(model) }
        // Gives the read its turns while the save is held: without the wait for the save, it
        // reaches the server now and is answered with what was there before. (Yields, not a
        // sleep: they can only let this pass wrongly, never fail it wrongly.)
        for _ in 0..<100 { await Task.yield() }
        server.gate.release(route)
        _ = try await saving.value
        return try await reading.value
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
        #expect(model.notifyAgain[run] == NotifyAgainState(sending: false, message: "Sent to your phones: they should arrive in a moment."))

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
}
