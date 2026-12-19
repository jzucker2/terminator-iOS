import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// The offline cache and the outbox, against the fake server and an in-memory store.
    /// Serialized: Core Data crashes when several containers load their stores at the same moment.
    @Suite("Syncing and offline changes", .serialized)
    struct SyncTests {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let container: ModelContainer
        let api: APIClient
        let clock = TestClock()

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: credentials)
        }

        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            return SyncEngine(api: api, store: await SyncStore.make(container: container), now: clock.now)
        }

        /// Reads with a fresh context, as the UI's main context would see it after a merge.
        func fetch<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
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
            #expect(try fetch(CachedProfile.self).first?.weekStart == "monday")
        }

        /// A day cached with the wrong date (saved under another calendar or time zone) gets the
        /// right one at the next sync, though the server hasn't changed it.
        @Test func aPulledDayGetsItsDateAgain() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let context = ModelContext(container)
            let rows = try context.fetch(FetchDescriptor<CachedDay>())
            for row in rows { row.date = .distantPast }
            try context.save()
            await engine.sync()
            let days = try fetch(CachedDay.self)
            #expect(!days.isEmpty)
            for day in days {
                #expect(day.date == DayKey(rawValue: day.dayKey)?.date())
            }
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
            // For the notification that says so at once: this activity's refusals since, in full,
            // and no other activity's.
            #expect(await engine.store.refusals(of: activity.id, since: .distantPast).first?.contains("Nope") == true)
            #expect(await engine.store.refusals(of: activity.id, since: .now.addingTimeInterval(60)).isEmpty)
            #expect(await engine.store.refusals(of: UUID(), since: .distantPast).isEmpty)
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
                clock.passRetryWait()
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
            server.gate.hold("GET ")
            let syncing = Task { await engine.sync() }
            await server.gate.arrival(of: "GET ")  // the pull is under way
            await engine.cancelSyncs()
            try await engine.store.wipe()
            server.gate.release("GET ")
            // Every write of a sync is done when its call returns (one task the engine tracks, its
            // fetches that task's children), so nothing can land after this.
            let report = await syncing.value
            #expect(report.outcome == .cancelled)
            #expect(try fetch(CachedActivity.self).isEmpty)
            #expect(try fetch(CachedProfile.self).isEmpty)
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
                context.insert(try SchemaV7.PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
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

        @Test func aVersion2StoreOnDiskMigratesAndKeepsItsProfileAndQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let user = UUID()
            let activity = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV2.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(SchemaV2.CachedProfile(userID: user, email: "ada@example.com", units: "imperial"))
                let rename = OutboxOperation.renameActivity(activityID: activity, name: "Mine", onStrava: false)
                context.insert(try SchemaV7.PendingOperation(operation: rename))
                try context.save()
            }

            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            let profile = try #require(try migrated.fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(profile.userID == user)
            #expect(profile.unitSystem == .imperial)
            #expect(profile.weekStart == nil)
            #expect(profile.firstWeekday == 2)  // Monday, as the server, until a pull says
            let queued = try migrated.fetch(FetchDescriptor<PendingOperation>())
            #expect(queued.first?.operation == .renameActivity(activityID: activity, name: "Mine", onStrava: false))
        }

        @Test func aVersion3StoreOnDiskMigratesAndKeepsItsActivitiesAndQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV3.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(SchemaV3.CachedActivity(
                    remoteID: id, stravaID: 42, displayName: "Morning Run", sportType: "Run", startDate: .now
                ))
                context.insert(try SchemaV7.PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }

            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            let activity = try #require(try migrated.fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(activity.remoteID == id)
            #expect(activity.sportType == "Run")
            #expect(activity.missing.isEmpty)  // until the next pull says
            let queued = try migrated.fetch(FetchDescriptor<PendingOperation>())
            #expect(queued.first?.operation == .renameActivity(activityID: id, name: "Mine", onStrava: false))
        }

        @Test func whatEachActivityIsMissingArrivesWithAPullAndAChangeHereClearsIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            func cached(_ name: String) throws -> CachedActivity? { try fetch(CachedActivity.self).first { $0.displayName == name } }
            // The fake server's: a run on the default shoes with Strava's name, and one without shoes.
            #expect(try cached("Morning Run")?.missing == [.shoes, .name])
            #expect(try cached("Tempo Tuesday")?.missing == [.shoes])
            #expect(try cached("Leg Day")?.missing.isEmpty == true)  // named like a preset

            // Shoes are the server's to judge (the default ones still count as missing), so an edit
            // waiting offline doesn't clear them; the server's answer does.
            let tempo = try #require(try cached("Tempo Tuesday")?.remoteID)
            server.isOffline = true
            try await engine.editActivity(tempo, ActivityEdit(gearID: "g1001"))  // the default shoes
            #expect(try cached("Tempo Tuesday")?.missing == [.shoes])
            server.isOffline = false
            await engine.sync()
            #expect(try cached("Tempo Tuesday")?.missing == [.shoes])  // still, as the server says

            try await engine.editActivity(tempo, ActivityEdit(gearID: "g1002"))
            await engine.sync()
            #expect(try cached("Tempo Tuesday")?.missing.isEmpty == true)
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

        @Test func aRenameWaitingOfflineLinksOrClearsThePresetAsTheServerWill() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let activity = try #require(server.withState { $0.activities.first })
            server.isOffline = true
            func cached() throws -> CachedActivity? { try fetch(CachedActivity.self).first { $0.remoteID == activity.id } }

            try await engine.renameActivity(activity.id, to: "Leg day", onStrava: false, preset: true)
            #expect(try cached()?.presetName == "Leg day")  // its icon is the preset's at once

            try await engine.renameActivity(activity.id, to: "Squats", onStrava: false)
            #expect(try cached()?.presetName == nil)  // renamed away from it: no preset's icon

            // A pull while it's still queued (the server failing it for now) shows the queued
            // change over the server's values, which still have a preset.
            server.withState {
                $0.activities[0].presetName = "Upper body"
                $0.failingRoutes["POST activities/"] = 503
            }
            server.isOffline = false
            await engine.sync()
            #expect(try cached()?.presetName == nil)
            #expect(try cached()?.displayName == "Squats")

            server.withState { $0.failingRoutes = [:] }
            clock.passRetryWait()
            await engine.sync()
            #expect(server.withState { $0.activities[0].presetName } == nil)
            #expect(try cached()?.presetName == nil)
        }
    }
}
