import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Apple Health's switches against a fake Health (`FakeHealthSource`): what's asked
/// for, watched and sent when they change, also while Health is still answering.
extension AppModelTests {
    /// What Health keeps in the host app's defaults, forgotten before and after each test.
    private static let healthKeys = ["health.connected", "health.sync.on", "health.sync.groupsOff", "health.readSomething"]
        + HealthMeasurementKind.allCases.map { "health.anchor.\($0.rawValue)" }

    private static func forgetHealth() {
        healthKeys.forEach(UserDefaults.standard.removeObject)
    }

    /// A model with Health, logged in and connected.
    private func connected(to source: FakeHealthSource) async throws -> AppModel {
        source.withState { $0.daily = [DailyTotalUpload(type: "steps", date: DayKey(date: .now), value: 5000, unit: "count")] }
        var configuration = AppConfiguration.fake(server: server)
        configuration.healthSource = source
        let model = AppModel(configuration: configuration)
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        try await model.connectHealth()
        return model
    }

    @Test func connectingAsksForWhatsOnAndSendsIt() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        #expect(model.isHealthConnected)
        #expect(source.withState { $0.authorizations } == [HealthSyncGroup.allCases])
        #expect(Set(source.withState { $0.watched }) == Set(HealthSyncGroup.allCases.flatMap(\.healthKitIdentifiers)))
        #expect(server.withState { $0.uploads.count } == 1)
    }

    @Test func syncSwitchedOffStopsWatchingAndSending() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        await model.setHealthSync(on: false)
        #expect(source.withState { $0.watched }.isEmpty)
        #expect(source.withState { $0.delivery }.isEmpty)
        let uploads = server.withState { $0.uploads.count }
        await model.uploadHealth()
        #expect(server.withState { $0.uploads.count } == uploads)
    }

    /// A group switched on, then off again while Health is still asking about it: the later
    /// switch stands, and the group isn't read.
    @Test func aLatePermissionAnswerDoesntUndoALaterSwitch() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        try await model.setHealthSync(.dailyTotals, on: false)
        source.gate.hold("authorize")
        let turningOn = Task { try await model.setHealthSync(.dailyTotals, on: true) }
        await source.gate.arrival(of: "authorize")
        try await model.setHealthSync(.dailyTotals, on: false)
        source.gate.release("authorize")
        try await turningOn.value
        #expect(!model.healthChoices.isSwitchedOn(.dailyTotals))
        #expect(!HealthSyncChoices.saved().isSwitchedOn(.dailyTotals))
        #expect(source.withState { $0.dailyReads } == 1)  // only when connecting
    }

    /// Health failing to ask leaves the switch off.
    @Test func aRefusedPermissionLeavesTheSwitchOff() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        try await model.setHealthSync(.dailyTotals, on: false)
        source.withState { $0.refusesAuthorization = true }
        await #expect(throws: FakeHealthSource.Refused.self) { try await model.setHealthSync(.dailyTotals, on: true) }
        #expect(!model.healthChoices.isSwitchedOn(.dailyTotals))
    }
}
