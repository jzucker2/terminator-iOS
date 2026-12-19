import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Apple Health's switches against a fake Health (`FakeHealthSource`): what's asked
/// for, watched and sent when they change, also while Health is still answering.
extension AppModelTests {
    /// What Health keeps in the host app's defaults, forgotten before and after each test.
    private static let healthKeys = [
        "health.connected", "health.sync.on", "health.sync.groupsOff", "health.sync.kindsOff", "health.sync.automatic",
        "health.sync.background", "health.readSomething", "health.backfill"
    ]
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
        #expect(source.withState { $0.authorizations } == [HealthSyncKind.allCases])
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
        #expect(source.withState { $0.dailyReads }.count == 1)  // only when connecting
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

    // MARK: Kinds, uploads and the backfill (0.30.0)

    /// A kind switched on asks Health about it alone, and is sent from then on.
    @Test func aKindSwitchedOnIsAskedForAlone() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        try await model.setHealthSync(.measurement(.bodyFat), on: false)
        #expect(!HealthSyncChoices.saved().sends(.measurement(.bodyFat)))
        #expect(!source.withState { $0.watched }.contains(HealthMeasurementKind.bodyFat.healthKitIdentifier))
        try await model.setHealthSync(.measurement(.bodyFat), on: true)
        #expect(source.withState { $0.authorizations }.last == [.measurement(.bodyFat)])
        #expect(source.withState { $0.watched }.contains(HealthMeasurementKind.bodyFat.healthKitIdentifier))
        // Steps back on bring running steps with them.
        try await model.setHealthSync(HealthSyncKind.steps, on: false)
        try await model.setHealthSync(HealthSyncKind.steps, on: true)
        #expect(source.withState { $0.authorizations }.last == [HealthSyncKind.steps, HealthSyncKind.runningSteps])
    }

    /// "Upload automatically" off: nothing's watched or sent on its own, and Send now still sends.
    @Test func uploadsOnlyWhenAskedWithAutomaticOff() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        await model.setHealthUploads(automatically: false)
        #expect(source.withState { $0.watched }.isEmpty)
        #expect(source.withState { $0.delivery }.isEmpty)
        let uploads = server.withState { $0.uploads.count }
        await model.uploadHealth(automatically: true)
        await model.backgroundRefresh()
        #expect(server.withState { $0.uploads.count } == uploads)
        await model.uploadHealth()  // Send now
        #expect(server.withState { $0.uploads.count } == uploads + 1)
    }

    /// "Upload in the background" off: watched while the app runs, but Health can't wake it.
    @Test func backgroundOffStillWatchesWhileOpen() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        #expect(!source.withState { $0.delivery }.isEmpty)
        await model.setHealthUploads(inBackground: false)
        #expect(Set(source.withState { $0.watched }) == Set(HealthSyncKind.identifiers(of: HealthSyncKind.allCases)))
        #expect(source.withState { $0.delivery }.isEmpty)
    }

    /// A backfill from Settings sends the older days and keeps where it got to; logging out
    /// forgets it.
    @Test func aBackfillSendsOlderDaysAndLoggingOutForgetsIt() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        let today = DayKey(date: .now)
        source.withState { state in
            state.daily = (0..<100).map { DailyTotalUpload(type: "steps", date: today.adding(days: -$0), value: 100, unit: "count") }
        }
        await model.startHealthBackfill(.sixMonths)
        let done = try #require(model.healthBackfill)
        #expect(done.isDone && done.sent == 100)
        #expect(!model.isBackfillingHealth && model.healthBackfillError == nil)
        await model.logOut()
        #expect(model.healthBackfill == nil)
        #expect(HealthBackfillProgress.saved() == nil)
    }

    /// No daily total switched on: nothing to send further back, and it says so.
    @Test func aBackfillNeedsADailyTotal() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        try await model.setHealthSync(.dailyTotals, on: false)
        await model.startHealthBackfill(.oneYear)
        #expect(model.healthBackfill == nil)
        #expect(model.healthBackfillError != nil)
    }

    /// Resetting the phone's data forgets a backfill's progress, so "Continue" isn't left showing.
    @Test func resettingLocalDataForgetsABackfill() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        let today = DayKey(date: .now)
        source.withState { state in
            state.daily = (0..<10).map { DailyTotalUpload(type: "steps", date: today.adding(days: -$0), value: 100, unit: "count") }
        }
        await model.startHealthBackfill(.sixMonths)
        #expect(model.healthBackfill != nil)
        await model.resetLocalData()
        #expect(model.healthBackfill == nil)
        #expect(HealthBackfillProgress.saved() == nil)
    }

    /// Stop tapped while a backfill is still starting (reading Health's oldest day): it stops,
    /// and nothing is saved or sent.
    @Test func stopWorksWhileABackfillStarts() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        let uploads = server.withState { $0.uploads.count }
        source.gate.hold("earliest")
        let starting = Task { await model.startHealthBackfill(.everything) }
        await source.gate.arrival(of: "earliest")
        #expect(model.isBackfillingHealth)
        model.stopHealthBackfill()
        source.gate.release("earliest")
        await starting.value
        #expect(!model.isBackfillingHealth)
        #expect(model.healthBackfill == nil && HealthBackfillProgress.saved() == nil)
        #expect(server.withState { $0.uploads.count } == uploads)
    }

    /// Resetting local data while a backfill starts: its answer doesn't bring it back.
    @Test func aResetWhileABackfillStartsForgetsIt() async throws {
        Self.forgetHealth()
        defer { Self.forgetHealth() }
        let source = FakeHealthSource()
        let model = try await connected(to: source)
        source.gate.hold("earliest")
        let starting = Task { await model.startHealthBackfill(.everything) }
        await source.gate.arrival(of: "earliest")
        let resetting = Task { await model.resetLocalData() }
        // The reset stops the backfill first; let the held read answer once it has.
        while model.healthBackfillGeneration == 0 { await Task.yield() }
        source.gate.release("earliest")
        await starting.value
        await resetting.value
        #expect(model.healthBackfill == nil && HealthBackfillProgress.saved() == nil)
        #expect(model.healthBackfillError == nil)
    }
}
