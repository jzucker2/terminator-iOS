import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Preferences: units, the week's first day, the step goal and name presets, changed
/// on the server (online only).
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
        #expect(server.withState { ($0.user.units, $0.user.weekStart, $0.user.dailyStepGoal) } == ("imperial", "sunday", 12_500))
        #expect(try profile()?.unitSystem == .imperial)
        #expect(try profile()?.firstWeekday == 1)
        #expect(try profile()?.dailyStepGoal == 12_500)
        // 0 removes the goal.
        try await model.setPreferences(PreferencesUpdate(dailyStepGoal: 0))
        #expect(try profile()?.dailyStepGoal == nil)
    }

    @Test func aPreferenceOfflineIsntChanged() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.isOffline = true
        await #expect(throws: (any Error).self) { try await model.setPreferences(PreferencesUpdate(units: "imperial")) }
        #expect(try profile()?.units == "metric")
        #expect(server.withState { $0.user.units } == "metric")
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
