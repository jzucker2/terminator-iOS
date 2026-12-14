import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// The offline cache and the outbox, against the fake server and an in-memory store.
/// Serialized: Core Data crashes when several containers load their stores at the same moment.
@Suite("Syncing and offline changes", .serialized)
struct SyncTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let container: ModelContainer
    let api: APIClient

    init() throws {
        container = try TerminatorStore.makeContainer(inMemory: true)
        api = APIClient(transport: server, credentials: credentials)
    }

    private func makeEngine() async throws -> SyncEngine {
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        return SyncEngine(api: api, store: await SyncStore.make(container: container))
    }

    /// Reads with a fresh context, as the UI's main context would see it after a merge.
    private func fetch<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
        try ModelContext(container).fetch(FetchDescriptor<Model>())
    }

    @Test func pullsEverythingIntoTheCache() async throws {
        let engine = try await makeEngine()
        let report = await engine.sync()
        #expect(report.outcome == .succeeded)
        #expect(try fetch(CachedActivity.self).count == 4)
        #expect(try fetch(CachedMeasurement.self).count == 2)
        #expect(try fetch(CachedDay.self).count == 5)
        #expect(try fetch(CachedProfile.self).first?.email == "ada@example.com")
    }

    @Test func deletionsOnTheServerReachTheCache() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.withState {
            $0.activities.removeFirst()
            $0.measurements.removeAll { $0.kind == "waist" }
            $0.days.removeLast()
        }
        await engine.sync()
        #expect(try fetch(CachedActivity.self).count == 3)
        #expect(try fetch(CachedMeasurement.self).map(\.kind) == ["weight"])
        #expect(try fetch(CachedDay.self).count == 4)
    }

    @Test func aRenameOfflineShowsAtOnceAndIsSentLater() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true

        try await engine.renameActivity(activity.id, to: "Hill repeats", onStrava: false)
        let offline = await engine.sync()
        #expect(offline.outcome == .offline)
        #expect(offline.pending == 1)
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == "Hill repeats")
        #expect(cached.syncState == .pendingUpdate)

        server.isOffline = false
        let online = await engine.sync()
        #expect(online.outcome == .succeeded)
        #expect(online.pending == 0)
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
        let synced = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(synced.syncState == .synced)
        #expect(synced.displayName == "Hill repeats")
    }

    @Test func twoRenamesOfflineSendOnlyTheLast() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true
        try await engine.renameActivity(activity.id, to: "First", onStrava: false)
        try await engine.renameActivity(activity.id, to: "Second", onStrava: false)
        #expect(try await engine.store.pendingCount() == 1)
        server.isOffline = false
        await engine.sync()
        #expect(server.requests.filter { $0.hasSuffix("/rename") }.count == 1)
        #expect(server.withState { $0.activities.first?.localName } == "Second")
    }

    @Test func aDeleteIsHiddenAtOnceAndPropagatesWhenOnline() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let weight = try #require(try fetch(CachedMeasurement.self).first { $0.kind == "weight" })
        server.isOffline = true

        try await engine.deleteMeasurement(localID: weight.localID)
        let visible = try ModelContext(container).fetch(FetchDescriptor(predicate: CachedMeasurement.visible))
        #expect(visible.map(\.kind) == ["waist"])

        server.isOffline = false
        await engine.sync()
        #expect(server.withState { $0.measurements.map(\.kind) } == ["waist"])
        #expect(try fetch(CachedMeasurement.self).map(\.kind) == ["waist"])
    }

    @Test func deletingSomethingNeverSentCancelsItWithoutTheNetwork() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        try await engine.addMeasurement(kind: .weight, value: 165, unit: "lb", at: .now)
        let added = try #require(try fetch(CachedMeasurement.self).first { $0.syncState == .pendingCreate })
        #expect(abs(added.value - 74.84) < 0.01)  // stored in kg

        try await engine.deleteMeasurement(localID: added.localID)
        #expect(try await engine.store.pendingCount() == 0)
        // Let the syncs those changes started finish while still offline. (One that read the
        // create before the delete and reached the server after would delete it there again:
        // correct, but not what this test is about.)
        await engine.sync(pull: false)
        server.isOffline = false
        let report = await engine.sync()
        #expect(report.pending == 0)
        #expect(server.withState { $0.measurements.count } == 2)
        #expect(try fetch(CachedMeasurement.self).count == 2)
    }

    @Test func aDeleteMadeWhileItsCreateIsInFlightStillReachesTheServer() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let localID = try await store.addMeasurement(
            MeasurementCreate(kind: "weight", value: 70, unit: "kg", measuredAt: .now), storedValue: 70, storedUnit: "kg"
        )
        let queued = try #require(try await store.pendingOperations().first)
        // The create reaches the server...
        let made = try await api.send(API.addMeasurement(MeasurementCreate(
            kind: "weight", value: 70, unit: "kg", measuredAt: .now
        )))
        // ...but the user deletes it before the answer is stored.
        try await store.deleteMeasurement(localID: localID)
        try await store.complete(queued.id, outcome: .created(localID: localID, made))
        #expect(try await store.pendingCount() == 1)

        await engine.sync()
        #expect(!server.withState { $0.measurements.contains { $0.id == made.id } })
        #expect(try fetch(CachedMeasurement.self).count == 2)
    }

    @Test func aMeasurementAddedOfflineGetsItsServerID() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        try await engine.addMeasurement(kind: .waist, value: 80, unit: "cm", at: .now)
        server.isOffline = false
        await engine.sync()
        let rows = try fetch(CachedMeasurement.self).filter { $0.kind == "waist" }
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.remoteID != nil && $0.syncState == .synced })
    }

    @Test func aChangeTheServerRefusesIsUndoneAndReported() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState { $0.forcedStatus = 422 }
        try await engine.renameActivity(activity.id, to: "Nope", onStrava: true)
        let report = await engine.sync(pull: false)
        #expect(report.pending == 0)
        #expect(try fetch(SyncIssue.self).count == 1)
        server.withState { $0.forcedStatus = nil }
        await engine.sync()
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == activity.displayName)
    }

    @Test func aServerErrorKeepsTheChangeQueuedInOrder() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.withState { $0.forcedStatus = 503 }
        try await engine.deleteDay(try #require(server.withState { $0.days.first?.day }))
        let report = await engine.sync(pull: false)
        #expect(report.pending == 1)
        #expect(try fetch(PendingOperation.self).first?.attempts == 1)
    }

    @Test func pullsDontOverwriteChangesStillQueued() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.store.renameActivity(activity.id, to: "Mine", onStrava: false)  // queued, not sent
        try await engine.store.applyActivities(server.withState { $0.activities }, complete: true)
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == "Mine")
    }

    @Test func wipeForgetsEverything() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        try await engine.store.wipe()
        #expect(try fetch(CachedActivity.self).isEmpty)
        #expect(try fetch(CachedProfile.self).isEmpty)
    }
}
