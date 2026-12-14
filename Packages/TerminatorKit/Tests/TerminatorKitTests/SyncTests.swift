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

    @Test func aChangeTheServerRefusesIsUndoneAndReported() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState { $0.forcedStatus = 422 }
        try await engine.renameActivity(activity.id, to: "Nope", onStrava: true)
        let report = await engine.sync(pull: false)
        #expect(report.pending == 0)
        #expect(try fetch(SyncIssue.self).count == 1)
        // For a bug report: what failed, not the name it was about.
        let issue = try #require(try await engine.store.issueMessages().first)
        #expect(issue.hasPrefix("Couldn't rename to “…”: "))
        #expect(!issue.contains("Nope"))
        server.withState { $0.forcedStatus = nil }
        await engine.sync()
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == activity.displayName)
    }

    @Test func aServerErrorKeepsTheChangeQueuedInOrder() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.withState { $0.forcedStatus = 503 }
        // Queued through the store, not the engine: the engine would also start a sync of its
        // own, and that one's try would count too.
        try await engine.store.deleteDay(try #require(server.withState { $0.days.first?.day }))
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

    // MARK: Review fixes

    @Test func aRenameOfAnActivityNotCachedYetIsQueuedAndSent() async throws {
        let engine = try await makeEngine()  // nothing pulled yet, as when a push wakes the app
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.store.renameActivity(activity.id, to: "Hill repeats", onStrava: false)
        #expect(try await engine.store.pendingCount() == 1)

        await engine.sync(pull: false)
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
    }

    @Test func aPullShowsARenameQueuedBeforeTheActivityWasCached() async throws {
        let engine = try await makeEngine()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true
        try await engine.store.renameActivity(activity.id, to: "Hill repeats", onStrava: false)
        try await engine.store.applyActivities(server.withState { $0.activities }, complete: true)
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == "Hill repeats")
        #expect(cached.syncState == .pendingUpdate)
    }

    @Test func anOlderRenamesAnswerDoesntHideANewerOne() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let activity = try #require(server.withState { $0.activities.first })
        try await store.renameActivity(activity.id, to: "First", onStrava: false)
        let first = try #require(try await store.pendingOperations().first)
        // "First" is on its way when the user renames it again...
        let answer = try await api.send(API.renameActivity(activity.id, ActivityRename(name: "First", strava: false)))
        try await store.renameActivity(activity.id, to: "Second", onStrava: false)
        // ...then the answer for "First" arrives.
        try await store.complete(first.id, outcome: .renamed(answer))
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == "Second")
        #expect(cached.syncState == .pendingUpdate)

        await engine.sync()
        #expect(server.withState { $0.activities.first?.localName } == "Second")
    }

    @Test func aChangeThatKeepsFailingIsGivenUpOnAndPullsStillHappen() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState {
            $0.failingRoutes = ["POST activities/": 500]
            $0.user.fullName = "Ada Lovelace"
        }
        try await engine.store.renameActivity(activity.id, to: "Stuck", onStrava: false)

        let first = await engine.sync()
        #expect(first.pending == 1)
        #expect(first.outcome != .succeeded)
        // The pull ran anyway: the new name from the server is cached.
        #expect(try fetch(CachedProfile.self).first?.fullName == "Ada Lovelace")

        for _ in 1..<SyncEngine.Limits().maxAttempts {
            await engine.sync(pull: false)
        }
        #expect(try await engine.store.pendingCount() == 0)
        #expect(try fetch(SyncIssue.self).count == 1)
    }

    @Test func beingOfflineDoesntCountAsAFailedTry() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        try await engine.store.deleteDay(try #require(server.withState { $0.days.first?.day }))
        for _ in 0..<(SyncEngine.Limits().maxAttempts + 2) {
            await engine.sync(pull: false)
        }
        #expect(try await engine.store.pendingCount() == 1)
        #expect(try fetch(PendingOperation.self).first?.attempts == 0)
    }

    @Test func callersArrivingDuringASyncShareOneFollowUp() async throws {
        let engine = try await makeEngine()
        server.withState { $0.responseDelay = .milliseconds(20) }
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<10 {
                group.addTask { await engine.sync() }
            }
        }
        let pulls = server.requests.filter { $0 == "GET users/me" }.count
        #expect(pulls == 2)
    }

    @Test func describesTheChangesWaitingWithoutWhatTheyChange() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState { $0.forcedStatus = 503 }
        try await engine.store.renameActivity(activity.id, to: "A secret name", onStrava: false)
        await engine.sync(pull: false)
        let lines = try await engine.store.outboxDiagnostics()
        #expect(lines.count == 1)
        #expect(lines.first?.hasPrefix("rename an activity, queued ") == true)
        #expect(lines.first?.contains("1 failed tries, last error: ") == true)
        #expect(lines.first?.contains("A secret name") == false)
    }

    @Test func syncsNeverOverlap() async throws {
        let engine = try await makeEngine()
        // Callers keep arriving across many syncs. (The moment between one sync ending and its
        // follow-up starting is too short to hit on purpose; this checks the rule as a whole.)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<400 {
                group.addTask {
                    try? await Task.sleep(for: .microseconds(index * 250))
                    await engine.sync(pull: index.isMultiple(of: 3))
                }
            }
        }
        #expect(server.withState { $0.maxInFlight } == 1)
    }

    @Test func cancellingASyncStopsItWritingAfterAWipe() async throws {
        let engine = try await makeEngine()
        server.withState { $0.responseDelay = .milliseconds(100) }
        let syncing = Task { await engine.sync() }
        try await Task.sleep(for: .milliseconds(150))  // the pull is under way
        await engine.cancelSyncs()
        try await engine.store.wipe()
        let report = await syncing.value
        #expect(report.outcome == .cancelled)
        try await Task.sleep(for: .milliseconds(400))
        #expect(try fetch(CachedActivity.self).isEmpty)
        #expect(try fetch(CachedProfile.self).isEmpty)
    }

    // MARK: Editing activities

    private func cachedActivity(_ id: UUID) throws -> CachedActivity {
        try #require(try fetch(CachedActivity.self).first { $0.remoteID == id })
    }

    @Test func anEditOfflineShowsAtOnceAndIsSentLater() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true

        try await engine.editActivity(activity.id, ActivityEdit(sportType: "TrailRun", gearID: "g1002", commute: true))
        let offline = await engine.sync()
        #expect(offline.outcome == .offline)
        let shown = try cachedActivity(activity.id)
        #expect(shown.sportType == "TrailRun")
        #expect(shown.gearID == "g1002")
        #expect(shown.commute == true)
        #expect(shown.syncState == .pendingUpdate)

        server.isOffline = false
        let online = await engine.sync()
        #expect(online.outcome == .succeeded)
        #expect(online.pending == 0)
        let sent = try #require(server.withState { $0.activities.first })
        #expect(sent.sportType == "TrailRun")
        #expect(sent.gearID == "g1002")
        #expect(sent.commute == true)
        #expect(try cachedActivity(activity.id).syncState == .synced)
    }

    @Test func twoEditsOfflineAreMergedAndSentOnce() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true
        try await engine.store.editActivity(activity.id, ActivityEdit(sportType: "TrailRun"))
        try await engine.store.editActivity(activity.id, ActivityEdit(description: "Hills"))
        try await engine.store.editActivity(activity.id, ActivityEdit(sportType: "VirtualRun"))
        #expect(try await engine.store.pendingCount() == 1)

        server.isOffline = false
        await engine.sync()
        #expect(server.requests.filter { $0.hasPrefix("PATCH activities/") }.count == 1)
        let sent = try #require(server.withState { $0.activities.first })
        #expect(sent.sportType == "VirtualRun")
        #expect(sent.description == "Hills")
    }

    @Test func anEditTheServerRefusesIsUndoneAndReported() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        // Removing gear is off on the server (403), and the change is refused for good.
        try await engine.store.editActivity(activity.id, ActivityEdit(removeGear: true))
        #expect(try cachedActivity(activity.id).gearID == nil)

        let report = await engine.sync()
        #expect(report.pending == 0)
        let issue = try #require(try await engine.store.issueMessages().first)
        #expect(issue.hasPrefix("Couldn't change an activity: Removing gear is turned off."))
        let cached = try cachedActivity(activity.id)
        #expect(cached.gearID == "g1001")
        #expect(cached.syncState == .synced)
    }

    @Test func anEditSentKeepsARenameStillQueuedOnShow() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState { $0.failingRoutes = ["POST activities": 503] }  // renames wait; edits go
        try await engine.store.editActivity(activity.id, ActivityEdit(sportType: "TrailRun"))
        try await engine.store.renameActivity(activity.id, to: "Hill repeats", onStrava: false)

        await engine.sync()
        let cached = try cachedActivity(activity.id)
        #expect(cached.sportType == "TrailRun")
        #expect(cached.displayName == "Hill repeats")
        #expect(cached.syncState == .pendingUpdate)
        #expect(try await engine.store.pendingCount() == 1)
    }

    @Test func aPullShowsAnEditQueuedBeforeTheActivityWasCached() async throws {
        let engine = try await makeEngine()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.store.editActivity(activity.id, ActivityEdit(trainer: true))
        try await engine.store.applyActivities(server.withState { $0.activities }, complete: true)
        let cached = try cachedActivity(activity.id)
        #expect(cached.trainer == true)
        #expect(cached.syncState == .pendingUpdate)

        await engine.sync()
        #expect(server.withState { $0.activities.first?.trainer } == true)
        #expect(try cachedActivity(activity.id).syncState == .synced)
    }

    @Test func anEmptyEditQueuesNothing() async throws {
        let engine = try await makeEngine()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.store.editActivity(activity.id, ActivityEdit())
        #expect(try await engine.store.pendingCount() == 0)
    }

    // MARK: Migrations

    @Test func aVersion1StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Terminator.store")
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: SchemaV1.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(old)
            context.insert(SchemaV1.CachedActivity(
                remoteID: id, stravaID: 42, displayName: "Morning Run", startDate: .now, gearID: "g1001"
            ))
            context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
            try context.save()
        }

        let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
        let activity = try #require(try migrated.fetch(FetchDescriptor<CachedActivity>()).first)
        #expect(activity.remoteID == id)
        #expect(activity.gearID == "g1001")
        #expect(activity.commute == nil)
        #expect(activity.activityDescription == nil)
        let queued = try migrated.fetch(FetchDescriptor<PendingOperation>())
        #expect(queued.first?.operation == .renameActivity(activityID: id, name: "Mine", onStrava: false))
    }

    @Test func aRenameQueuedBeforePresetsExistedStillDecodes() throws {
        let id = UUID()
        let old = Data("""
        {"renameActivity": {"activityID": "\(id.uuidString)", "name": "Mine", "onStrava": false}}
        """.utf8)
        let operation = try JSONCoding.makeDecoder().decode(OutboxOperation.self, from: old)
        #expect(operation == .renameActivity(activityID: id, name: "Mine", onStrava: false, preset: nil))
    }

    @Test func aPresetRenameIsSentAsAPreset() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.renameActivity(activity.id, to: "Leg day", onStrava: false, preset: true)
        await engine.sync(pull: false)
        let renamed = try #require(server.withState { $0.activities.first })
        #expect(renamed.localName == "Leg day")
        #expect(renamed.presetName == "Leg day")
    }
}
