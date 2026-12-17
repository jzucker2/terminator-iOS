import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// A queued change the server keeps failing (a 5xx, a 429) waits longer before each try, and
    /// the changes after it wait behind it; pull to refresh tries it at once.
    @Suite("Waiting between tries", .serialized)
    struct RetrySyncTests {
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

        func fetch<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
            try ModelContext(container).fetch(FetchDescriptor<Model>())
        }

        var renames: Int { server.requests.filter { $0.hasSuffix("/rename") }.count }

        /// The first cached activity, renamed through the store, so no send starts in the background.
        func queueRename(_ engine: SyncEngine, to name: String = "Hill repeats") async throws -> UUID {
            let id = try #require(server.withState { $0.activities.first?.id })
            try await engine.store.renameActivity(id, to: name, onStrava: false)
            return id
        }

        @Test func aFailedChangeWaitsBeforeItsNextTry() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 503 }
            _ = try await queueRename(engine)
            await engine.sync(pull: false)
            #expect(renames == 1)
            let row = try #require(try fetch(PendingOperation.self).first)
            #expect(row.nextAttemptAt == clock.now() + 60)

            // The server is back, but the wait isn't over: not asked again.
            server.withState { $0.failingRoutes = [:] }
            clock.advance(by: 59)
            await engine.sync(pull: false)
            #expect(renames == 1)
            #expect(try fetch(PendingOperation.self).count == 1)

            clock.advance(by: 2)
            await engine.sync(pull: false)
            #expect(renames == 2)
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        /// Log out and Start Over wipe the cache after cancelling syncs: a try still waiting
        /// mustn't send a discarded change afterwards, or write it back (Bugbot on #34).
        @Test func cancellingSyncsCancelsTheWaitingTry() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 503 }
            _ = try await queueRename(engine)
            await engine.sync(pull: false)
            #expect(await engine.retry != nil)
            await engine.cancelSyncs()
            #expect(await engine.retry == nil)
        }

        @Test func theWaitsGrowAndTheFifthFailureGivesUp() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 500 }
            _ = try await queueRename(engine)
            var waits: [TimeInterval] = []
            for _ in 1..<SyncEngine.Limits().maxAttempts {
                await engine.sync(pull: false)
                let next = try #require(try fetch(PendingOperation.self).first?.nextAttemptAt)
                waits.append(next.timeIntervalSince(clock.now()))
                clock.advance(by: next.timeIntervalSince(clock.now()))
            }
            #expect(waits == [60, 300, 1800, 7200])
            await engine.sync(pull: false)
            #expect(renames == 5)
            #expect(try fetch(PendingOperation.self).isEmpty)
            #expect(try fetch(SyncIssue.self).count == 1)
        }

        @Test func laterChangesWaitBehindIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 503 }
            _ = try await queueRename(engine)
            let day = try #require(server.withState { $0.days.first?.day })
            try await engine.store.deleteDay(day)
            await engine.sync(pull: false)
            // Sent in order: the day's delete waits behind the rename, not sent past it.
            #expect(!server.requests.contains { $0.hasPrefix("DELETE apple-health/daily/") })
            server.withState { $0.failingRoutes = [:] }
            await engine.sync(pull: false)
            #expect(!server.requests.contains { $0.hasPrefix("DELETE apple-health/daily/") })
            clock.passRetryWait()
            await engine.sync(pull: false)
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        @Test func pullToRefreshTriesAWaitingChangeAtOnce() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 503 }
            _ = try await queueRename(engine)
            await engine.sync(pull: false)
            server.withState { $0.failingRoutes = [:] }
            await engine.sync(.everything)
            #expect(renames == 2)
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        @Test func theWaitOutlastsARestart() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 503 }
            _ = try await queueRename(engine)
            await engine.sync(pull: false)
            server.withState { $0.failingRoutes = [:] }
            // The app quits and opens again before the wait is over: the server isn't asked yet.
            let again = SyncEngine(api: api, store: await SyncStore.make(container: container), now: clock.now)
            await again.sync()
            #expect(renames == 1)
            #expect(try fetch(PendingOperation.self).count == 1)
        }

        @Test func aNewChangeToTheSameThingIsTriedAtOnce() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST activities/"] = 503 }
            _ = try await queueRename(engine)
            await engine.sync(pull: false)
            server.withState { $0.failingRoutes = [:] }
            // Renamed again: the newer change replaces the one that failed, and goes now.
            _ = try await queueRename(engine, to: "Tempo")
            await engine.sync(pull: false)
            #expect(renames == 2)
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        @Test func aVersion7StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV7.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let row = try SchemaV7.PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false))
                row.attempts = 2
                context.insert(row)
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            let row = try #require(try migrated.fetch(FetchDescriptor<PendingOperation>()).first)
            #expect(row.operation == .renameActivity(activityID: id, name: "Mine", onStrava: false))
            #expect(row.attempts == 2)
            #expect(row.nextAttemptAt == nil)  // tried at the next sync, as before
        }
    }
}
