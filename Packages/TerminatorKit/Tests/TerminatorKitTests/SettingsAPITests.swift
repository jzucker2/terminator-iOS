import Foundation
import Testing
@testable import TerminatorKit

/// Settings' preferences and name presets, against the fake server's copy of the server's rules.
@Suite("Preferences and name presets")
struct SettingsAPITests {
    let server = FakeTerminatorServer()
    let api: APIClient

    init() {
        api = APIClient(transport: server, credentials: InMemoryCredentialStore())
    }

    func logIn() async throws {
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
    }

    @Test func preferencesSendOnlyWhatChanged() throws {
        let body = try #require(API.updatePreferences(PreferencesUpdate(weekStart: "sunday")).body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json.keys.sorted() == ["week_start"])
        #expect(json["week_start"] as? String == "sunday")
    }

    @Test func unitsWeekStartAndAStepGoalAreSaved() async throws {
        try await logIn()
        var user = try await api.send(API.updatePreferences(PreferencesUpdate(units: "imperial", weekStart: "sunday")))
        #expect(user.units == "imperial")
        #expect(user.weekStart == "sunday")
        user = try await api.send(API.updatePreferences(PreferencesUpdate(dailyStepGoal: 9000)))
        #expect(user.dailyStepGoal == 9000)
        #expect(user.units == "imperial")  // what wasn't sent stays
        // 0 removes the goal.
        user = try await api.send(API.updatePreferences(PreferencesUpdate(dailyStepGoal: 0)))
        #expect(user.dailyStepGoal == nil)
    }

    @Test func aStepGoalOverTheMostIsRefused() async throws {
        try await logIn()
        await #expect(throws: APIError.self) {
            try await api.send(API.updatePreferences(PreferencesUpdate(dailyStepGoal: UserDTO.stepGoalMax + 1)))
        }
    }

    @Test func aSportsNamesAreReplacedInOrderAndRemoved() async throws {
        try await logIn()
        var presets = try await api.send(API.namePresets())
        #expect(presets.defaults)
        presets = try await api.send(API.setNamePresets(sport: "Run", names: ["Tempo", "  Long   run ", "", "Tempo"]))
        #expect(presets.forSport("Run") == ["Tempo", "Long run"])  // tidied, without blanks or repeats
        #expect(!presets.defaults)
        #expect(presets.sports == ["Run", "Workout"])
        presets = try await api.send(API.removeNamePresets(sport: "Run"))
        #expect(presets.sports == ["Workout"])
        // An empty list removes the sport too.
        presets = try await api.send(API.setNamePresets(sport: "Workout", names: []))
        #expect(presets.presets.isEmpty)
        presets = try await api.send(API.resetNamePresets())
        #expect(presets.defaults)
        #expect(presets.presets == FakeTerminatorServer.State.defaultNamePresets)
        #expect(server.requests.contains("PUT users/me/name-presets/Run"))
        #expect(server.requests.contains("DELETE users/me/name-presets/Run"))
        #expect(server.requests.contains("DELETE users/me/name-presets"))
    }

    @Test func tooManyNamesAreRefusedWithTheServersReason() async throws {
        try await logIn()
        let names = (1...NamePresets.maxNamesPerSport + 1).map { "Name \($0)" }
        do {
            _ = try await api.send(API.setNamePresets(sport: "Run", names: names))
            Issue.record("Expected a refusal")
        } catch let APIError.http(status, detail) {
            #expect(status == 422)
            #expect(detail == "At most 30 names per sport type.")
        }
        #expect(try await api.send(API.namePresets()).defaults)  // nothing saved
    }

    @Test func cleaningMatchesTheServer() {
        #expect(NamePresets.cleaned([" Leg  day", "Leg day", "\u{200B}", "leg day"]) == ["Leg day", "leg day"])
    }
}
