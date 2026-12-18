import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Preferences: units, the week's first day and the step goal, changed through the
/// outbox (offline too, 0.22.0); name presets, changed on the server (online only).
extension AppModelTests {
    private func profile() throws -> CachedProfile? {
        try model.container.mainContext.fetch(FetchDescriptor<CachedProfile>()).first
    }

    @Test func unitsTheWeeksFirstDayAndTheStepGoalAreSavedAndCached() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        try await model.setPreferences(PreferencesUpdate(units: "imperial"))
        try await model.setPreferences(PreferencesUpdate(weekStart: "sunday"))
        try await model.setPreferences(PreferencesUpdate(dailyStepGoal: 12_500))
        // Each save starts a sync, and one that read the profile before a later save could
        // still be writing it: this waits for a sync started after them all.
        await model.refresh()
        #expect(server.withState { ($0.user.units, $0.user.weekStart, $0.user.dailyStepGoal) } == ("imperial", "sunday", 12_500))
        #expect(try profile()?.unitSystem == .imperial)
        #expect(try profile()?.firstWeekday == 1)
        #expect(try profile()?.dailyStepGoal == 12_500)
        // 0 removes the goal.
        try await model.setPreferences(PreferencesUpdate(dailyStepGoal: 0))
        await model.refresh()
        #expect(try profile()?.dailyStepGoal == nil)
    }

    @Test func aPreferenceOfflineShowsAtOnceAndIsSentLater() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        server.isOffline = true
        try await model.setPreferences(PreferencesUpdate(units: "imperial"))
        #expect(try profile()?.units == "imperial")
        #expect(try profile()?.syncState == .pendingUpdate)
        #expect(server.withState { $0.user.units } == "metric")
        server.isOffline = false
        await model.refresh()
        #expect(server.withState { $0.user.units } == "imperial")
        #expect(try profile()?.syncState == .synced)
    }

    @Test func namePresetsAreEditedResetAndKeptAsTheServerAnswers() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        try await model.setNamePresets(sport: "Run", names: ["Tempo", "Long run"])
        #expect(model.namePresets?.forSport("Run") == ["Tempo", "Long run"])
        try await model.setNamePresets(sport: "Run", names: ["Long run", "Tempo"])  // reordered
        #expect(model.namePresets?.forSport("Run") == ["Long run", "Tempo"])
        try await model.removeNamePresets(sport: "Workout")
        #expect(model.namePresets?.sports == ["Run"])
        #expect(model.namePresets?.defaults == false)
        try await model.resetNamePresets()
        #expect(model.namePresets?.presets == FakeTerminatorServer.State.defaultNamePresets)
        #expect(model.namePresets?.defaults == true)
    }

    @Test func aRefusedPresetChangeLeavesThemAsTheyWere() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let before = model.namePresets
        let tooMany = (0...NamePresets.maxNamesPerSport).map { "Name \($0)" }
        await #expect(throws: APIError.self) { try await model.setNamePresets(sport: "Run", names: tooMany) }
        #expect(model.namePresets == before)
    }

    @Test func aPresetAnswerArrivingAfterLoggingOutIsDropped() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "PUT users/me/name-presets/Run"
        server.gate.hold(route)
        let model = model
        let saving = Task { try await model.setNamePresets(sport: "Run", names: ["Tempo"]) }
        await server.gate.arrival(of: route)
        await model.logOut()
        server.gate.release(route)
        _ = try? await saving.value
        #expect(model.namePresets == nil)
    }
}

extension AppModelTests {
    /// A refresh's read of the presets, on its way when they're changed, doesn't put back the
    /// old ones. The change is made as `changeNamePresets` makes it, without the sync it starts:
    /// that sync reads the presets again, so it can't tell an old answer from a new one here.
    @Test func aPresetReadFromBeforeAChangeIsDropped() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "GET users/me/name-presets"
        server.gate.hold(route)
        let model = model
        let reading = Task { await model.loadNamePresets() }
        await server.gate.arrival(of: route)
        // A change answered while the read waits; the read then answers with the server's old
        // presets, as one answered first but arriving after would.
        let changed = NamePresets(presets: ["Run": ["Tempo"]], defaults: false)
        model.namePresetsChanges += 1
        model.namePresets = changed
        server.gate.release(route)
        await reading.value
        #expect(model.namePresets == changed)
    }

    /// Logging out ends the old login's request (`APIClient`'s sessions), and `setPreferences`
    /// checks the session too: either way the new login's cache keeps what it pulled.
    @Test func aPreferenceAnswerArrivingAfterLoggingOutIsntCached() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "PATCH users/me/preferences"
        server.gate.hold(route)
        let model = model
        let saving = Task { try await model.setPreferences(PreferencesUpdate(units: "imperial")) }
        await server.gate.arrival(of: route)
        await model.logOut()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.gate.release(route)
        _ = try? await saving.value
        let cached = try model.container.mainContext.fetch(FetchDescriptor<CachedProfile>()).first
        #expect(cached?.units == "metric")
    }
}

/// Settings' step goal stepper: multiples of 500, so a goal set elsewhere can still reach 0.
@Suite("Step goal stepper")
@MainActor
struct StepGoalStepperTests {
    @Test func stepsToMultiplesOf500WithinTheRange() {
        #expect(PreferencesSection.goalStepped(10_300, up: false) == 10_000)
        #expect(PreferencesSection.goalStepped(10_300, up: true) == 10_500)
        #expect(PreferencesSection.goalStepped(10_000, up: false) == 9_500)
        #expect(PreferencesSection.goalStepped(300, up: false) == 0)
        #expect(PreferencesSection.goalStepped(0, up: false) == 0)
        #expect(PreferencesSection.goalStepped(0, up: true) == 500)
        #expect(PreferencesSection.goalStepped(UserDTO.stepGoalMax, up: true) == UserDTO.stepGoalMax)
    }
}
