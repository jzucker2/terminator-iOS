import Foundation
import Testing
@testable import TerminatorKit

/// ``HealthSync`` against ``FakeHealthSource`` and the fake server: what's read, watched and
/// sent, and what happens when calls overlap (held at the gates, never timed).
@Suite(.serialized) struct HealthSyncTests {
    let server = FakeTerminatorServer()
    let source = FakeHealthSource()
    /// One store, cleared as each test starts: a store each would leave a file per test in the
    /// Mac's preferences on every run. So the tests run one at a time (they take milliseconds).
    static let suite = "HealthSyncTests"
    var defaults: UserDefaults { UserDefaults(suiteName: Self.suite)! }
    let health: HealthSync

    init() async throws {
        UserDefaults().removePersistentDomain(forName: Self.suite)
        let api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        health = HealthSync(source: source, api: api, defaults: UserDefaults(suiteName: Self.suite)!)
        try await health.requestAuthorization(for: HealthSyncGroup.allCases)
        source.withState { $0.daily = [DailyTotalUpload(type: "steps", date: DayKey(date: .now), value: 5000, unit: "count")] }
    }

    /// A second store, empty: Health never connected.
    static func unconnected() -> UserDefaults {
        UserDefaults().removePersistentDomain(forName: "HealthSyncTests.unconnected")
        return UserDefaults(suiteName: "HealthSyncTests.unconnected")!
    }

    static func weighing(_ kilograms: Double) -> HealthSampleUpload {
        HealthSampleUpload(id: UUID().uuidString, type: "weight", value: kilograms, unit: "kg", date: .now, sourceName: "Scale")
    }

    func choose(_ groups: Set<HealthSyncGroup>) {
        HealthSyncChoices(groupsOff: Set(HealthSyncGroup.allCases).subtracting(groups)).save(in: defaults)
    }

    var uploads: [HealthUpload] { server.withState { $0.uploads } }

    @Test func sendsWhatsNewSinceTheLastUpload() async throws {
        await source.add([Self.weighing(70)], of: .weight)
        let first = try await health.upload()
        #expect(first.samples == 1 && first.days == 1)
        await source.add([Self.weighing(69.5)], of: .weight)
        _ = try await health.upload()
        #expect(uploads.map(\.samples.count) == [1, 1])
        #expect(uploads.last?.samples.first?.value == 69.5)
    }

    @Test func aFailedUploadKeepsItsAnchors() async throws {
        await source.add([Self.weighing(70)], of: .weight)
        server.isOffline = true
        await #expect(throws: (any Error).self) { try await health.upload() }
        server.isOffline = false
        _ = try await health.upload()
        #expect(uploads.map(\.samples.count) == [1])  // sent again, not lost
    }

    @Test func aGroupSwitchedOffIsntReadAndCarriesOnWhereItStopped() async throws {
        await source.add([Self.weighing(70)], of: .weight)
        choose([.dailyTotals])
        _ = try await health.upload()
        #expect(source.withState { $0.reads }.isEmpty)
        #expect(uploads.map(\.samples.count) == [0])
        choose(Set(HealthSyncGroup.allCases))
        _ = try await health.upload()
        #expect(uploads.last?.samples.count == 1)
    }

    @Test func nothingSwitchedOnSendsNothing() async throws {
        HealthSyncChoices(isOn: false).save(in: defaults)
        await #expect(throws: CancellationError.self) { try await health.upload() }
        #expect(uploads.isEmpty)
    }

    @Test func callersAtOnceShareOneUpload() async throws {
        await source.add([Self.weighing(70)], of: .weight)
        server.gate.hold("POST apple-health/samples")
        async let first = health.upload()
        await server.gate.arrival(of: "POST apple-health/samples")
        async let second = health.upload()
        await health.untilWaiting(1)  // joined the first
        server.gate.release("POST apple-health/samples")
        #expect(try await first == second)
        #expect(uploads.count == 1)
    }

    @Test func aWaitingUploadSendsWhatsSwitchedOnWhenItsTurnComes() async throws {
        await source.add([Self.weighing(70)], of: .weight)
        choose([.measurements])
        server.gate.hold("POST apple-health/samples")
        let first = Task { try await health.upload() }
        await server.gate.arrival(of: "POST apple-health/samples")
        choose(Set(HealthSyncGroup.allCases))  // daily totals on: not in the one under way
        let second = Task { try await health.upload() }
        await health.untilWaiting(1)
        choose([.dailyTotals])  // and measurements off, while it waits
        await source.add([Self.weighing(69)], of: .weight)
        server.gate.release("POST apple-health/samples")
        _ = try await first.value
        _ = try await second.value
        #expect(uploads.map(\.samples.count) == [1, 0])
        #expect(uploads.map(\.daily.count) == [0, 1])
        #expect(source.withState { $0.reads } == HealthMeasurementKind.allCases)  // read once, by the first
    }

    @Test func aLogOutStopsTheUploadUnderWayAndTheOneWaiting() async throws {
        await source.add([Self.weighing(70)], of: .weight)
        choose([.measurements])
        server.gate.hold("POST apple-health/samples")
        let first = Task { try await health.upload() }
        await server.gate.arrival(of: "POST apple-health/samples")
        choose(Set(HealthSyncGroup.allCases))
        let second = Task { try await health.upload() }
        await health.untilWaiting(1)
        await health.reset()
        server.gate.release("POST apple-health/samples")
        await #expect(throws: (any Error).self) { try await first.value }  // cut short
        await #expect(throws: CancellationError.self) { try await second.value }
        #expect(uploads.isEmpty)
        // No anchor kept: the next login sends it all again.
        _ = try await health.upload()
        #expect(uploads.map(\.samples.count) == [1])
    }

    @Test func watchesWhatsSwitchedOnAndStops() async throws {
        await health.startObserving([.measurements]) {}
        let measured = Set(HealthSyncGroup.measurements.healthKitIdentifiers)
        #expect(Set(source.withState { $0.watched }) == measured)
        #expect(source.withState { $0.delivery } == measured)
        await health.stopObserving()
        #expect(source.withState { $0.watched }.isEmpty)
        #expect(source.withState { $0.delivery }.isEmpty)
    }

    @Test func aChangeOfSwitchesDuringAStartLeavesDeliveryMatchingWhatsWatched() async throws {
        let firstDaily = try #require(HealthSyncGroup.dailyTotals.healthKitIdentifiers.first)
        source.gate.hold("delivery on \(firstDaily)")
        let starting = Task { await health.startObserving(HealthSyncGroup.allCases) {} }
        await source.gate.arrival(of: "delivery on \(firstDaily)")
        await health.startObserving([.measurements]) {}  // daily totals off while it waits
        source.gate.release("delivery on \(firstDaily)")
        await starting.value
        let measured = Set(HealthSyncGroup.measurements.healthKitIdentifiers)
        #expect(Set(source.withState { $0.watched }) == measured)
        #expect(source.withState { $0.delivery } == measured)
    }

    /// HealthKit refusing to wake the app for a type: asked again the next time observers start.
    @Test func backgroundDeliveryRefusedIsAskedAgain() async throws {
        let weight = HealthMeasurementKind.weight.healthKitIdentifier
        source.withState { $0.refusesDelivery = [weight] }
        await health.startObserving([.measurements]) {}
        #expect(!source.withState { $0.delivery }.contains(weight))
        source.withState { $0.refusesDelivery = [] }
        await health.startObserving([.measurements]) {}  // as at the next launch or switch change
        #expect(source.withState { $0.delivery } == Set(HealthSyncGroup.measurements.healthKitIdentifiers))
    }

    /// Asked again while a pass is under way, after that pass found the type refused: the pass
    /// runs once more, rather than the ask being dropped.
    @Test func deliveryAskedAgainDuringAPassIsntLost() async throws {
        let measured = HealthSyncGroup.measurements.healthKitIdentifiers
        let (refused, later) = (measured[0], measured[1])
        source.withState { $0.refusesDelivery = [refused] }
        source.gate.hold("delivery on \(later)")
        let starting = Task { await health.startObserving([.measurements]) {} }
        await source.gate.arrival(of: "delivery on \(later)")  // the refused one has been tried
        source.withState { $0.refusesDelivery = [] }
        await health.startObserving([.measurements]) {}  // returns at once: a pass is under way
        source.gate.release("delivery on \(later)")
        await starting.value
        #expect(source.withState { $0.delivery } == Set(measured))
    }

    @Test func notConnectedWatchesNothing() async throws {
        let api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        let fresh = HealthSync(source: source, api: api, defaults: Self.unconnected())
        await fresh.startObserving(HealthSyncGroup.allCases) {}
        #expect(source.withState { $0.watched }.isEmpty)
    }

    @Test func aRefusedRequestLeavesItNotConnected() async throws {
        source.withState { $0.refusesAuthorization = true }
        let api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        let fresh = HealthSync(source: source, api: api, defaults: Self.unconnected())
        await #expect(throws: FakeHealthSource.Refused.self) { try await fresh.requestAuthorization(for: [.measurements]) }
        #expect(!fresh.isConnected)
    }
}
