import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Preferences: units, the week's first day and the step goal, changed through the
/// outbox (offline too, 0.22.0); name presets likewise (0.43.0), but for going back to the defaults.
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

    private func presets() throws -> NamePresets? {
        try model.container.mainContext.fetch(FetchDescriptor<CachedNamePresets>()).first?.presets
    }

    @Test func namePresetsAreEditedOfflineSentAndReset() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.isOffline = true
        try await model.setNamePresets(sport: "Run", names: ["Tempo", "Long run"])
        #expect(try presets()?.forSport("Run") == ["Tempo", "Long run"])
        try await model.setNamePresets(sport: "Run", names: ["Long run", "Tempo"])  // reordered
        #expect(try presets()?.forSport("Run") == ["Long run", "Tempo"])
        try await model.removeNamePresets(sport: "Workout")
        #expect(try presets()?.sports == ["Run"])
        #expect(try presets()?.defaults == false)
        // Only the server knows the defaults: not offline, nor while changes wait.
        await #expect(throws: (any Error).self) { try await model.resetNamePresets() }
        server.isOffline = false
        await model.refresh()
        #expect(server.withState { $0.namePresetsNow } == ["Run": ["Long run", "Tempo"]])
        try await model.resetNamePresets()
        #expect(try presets()?.presets == FakeTerminatorServer.State.defaultNamePresets)
        #expect(try presets()?.defaults == true)
    }

    @Test func aPresetChangeTheServerWouldRefuseLeavesThemAsTheyWere() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let before = try presets()
        let tooMany = (0...NamePresets.maxNamesPerSport).map { "Name \($0)" }
        await #expect(throws: NamePresetChange.Problem.self) { try await model.setNamePresets(sport: "Run", names: tooMany) }
        #expect(try presets() == before)
        #expect(server.withState { $0.namePresets } == nil)
    }

    @Test func aPresetChangeSentAsTheUserLogsOutIsntCached() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let route = "PUT users/me/name-presets/Run"
        server.gate.hold(route)
        try await model.setNamePresets(sport: "Run", names: ["Tempo"])
        await server.gate.arrival(of: route)
        await model.logOut()
        server.gate.release(route)
        await model.refresh()
        #expect(try presets() == nil)
    }
}

extension AppModelTests {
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
