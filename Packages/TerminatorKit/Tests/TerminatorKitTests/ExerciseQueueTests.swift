import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// What's left queued for an exercise after a send fails, and what a newer server brings
    /// (found reviewing 0.47.0).
    @Suite("Exercises' queued changes", .serialized)
    struct ExerciseQueueTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            let engine = SyncEngine(api: api, store: await SyncStore.make(container: container))
            try await engine.refreshExercises()
            return engine
        }

        func plank() throws -> CachedExercise {
            let id = try #require(FakeTerminatorServer.sampleExercises.first { $0.fields.name == "Plank" }).id
            return try #require(try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()).first { $0.localID == id })
        }

        func theirs() throws -> ExerciseFields? {
            let id = try plank().localID
            return server.withState { $0.exercises.theirs[id]?.fields }
        }

        func edit(_ engine: SyncEngine, _ change: (inout ExerciseFields) -> Void) async throws {
            let row = try plank()
            var fields = row.fields
            change(&fields)
            try await engine.store.updateExercise(row.localID, from: row.fields, to: fields)
        }

        /// Marks the oldest change as being sent, does `meanwhile`, and leaves it queued, as when
        /// its request fails offline.
        func whileSendingFails(_ engine: SyncEngine, _ meanwhile: () async throws -> Void) async throws {
            let oldest = try #require(try await engine.store.pendingOperations().first)
            #expect(try await engine.store.beginSending(oldest.id) != nil)
            try await meanwhile()
            await engine.store.endSending()
        }

        @Test func anOlderEditLeftQueuedDoesntOverwriteANewerOne() async throws {
            let engine = try await makeEngine()
            try await edit(engine) { $0.name = "First"; $0.level = "expert" }
            try await whileSendingFails(engine) { try await edit(engine) { $0.name = "Second" } }
            try await edit(engine) { $0.holdSeconds = 45 }
            #expect(try plank().name == "Second")
            await engine.sync()
            let sent = try #require(try theirs())
            #expect(sent.name == "Second" && sent.holdSeconds == 45 && sent.level == "expert")
            #expect(try plank().fields == sent)
            #expect(try plank().syncState == .synced)
        }

        @Test func anEditAfterAnUndoDoesntBringBackWhatWasUndone() async throws {
            let engine = try await makeEngine()
            try await edit(engine) { $0.name = "First" }
            try await whileSendingFails(engine) { try await engine.store.deleteExercise(try plank().localID) }
            #expect(try plank().name == "Plank")
            try await edit(engine) { $0.holdSeconds = 45 }
            try await edit(engine) { $0.level = "expert" }  // merged with the one after the undo
            #expect(try plank().name == "Plank")
            await engine.sync()
            let sent = try #require(try theirs())
            #expect(sent.name == "Plank" && sent.holdSeconds == 45 && sent.level == "expert")
            #expect(try plank().fields == sent)
            #expect(try plank().syncState == .synced)
        }

        /// The library's own may have changed with the server: what was kept isn't shown as it.
        @Test func aNewServersLibraryForgetsTheOldOriginal() async throws {
            let engine = try await makeEngine()
            try await edit(engine) { $0.name = "My plank" }
            await engine.sync()
            #expect(try plank().original != nil)
            let id = try plank().localID
            server.withState { state in
                state.serverVersion = "0.99.0"
                for index in state.exercises.library.indices where state.exercises.library[index].id == id {
                    state.exercises.library[index].fields.description = "New instructions"
                }
            }
            try await engine.refreshExercises()
            #expect(try plank().original == nil)
            #expect(try plank().name == "My plank")
            try await engine.store.deleteExercise(id)
            await #expect(throws: ExerciseRules.Problem.beingUndone) { try await edit(engine) { $0.level = "expert" } }
            await engine.sync()
            #expect(try plank().fields.description == "New instructions")
            #expect(try plank().name == "Plank")
        }

        /// A newer server's category, or a longer list than this version allows: only what's
        /// edited is checked, since only that is sent.
        @Test func whatThisVersionDoesntKnowDoesntBlockAnEditOfTheRest() async throws {
            server.withState { state in
                for index in state.exercises.library.indices where state.exercises.library[index].fields.name == "Plank" {
                    state.exercises.library[index].fields.category = "aquatic"
                    state.exercises.library[index].fields.cues = Array(repeating: "Slow", count: ExerciseRules.linesMax + 1)
                }
            }
            let engine = try await makeEngine()
            try await edit(engine) { _ in }
            #expect(try await engine.store.pendingOperations().isEmpty)
            try await edit(engine) { $0.holdSeconds = 45 }
            #expect(try plank().fields.category == "aquatic")
            #expect(try plank().fields.holdSeconds == 45)
            let queued = try #require(try await engine.store.pendingOperations().first?.operation)
            guard case let .updateExercise(_, change) = queued else { return #expect(Bool(false), "\(queued)") }
            #expect(change.changed == [.holdSeconds])
            // What is edited is still checked.
            await #expect(throws: ExerciseRules.Problem.self) { try await edit(engine) { $0.category = "floor" } }
            await #expect(throws: ExerciseRules.Problem.self) { try await edit(engine) { $0.name = " " } }
        }

        @Test func aMuscleMadeTheMainOneIsNoLongerAHelpingOne() async throws {
            let engine = try await makeEngine()
            try await edit(engine) { $0.secondaryMuscles = ["glutes", "lats"] }
            try await edit(engine) { $0.muscles = ["glutes"] }
            #expect(try plank().fields.secondaryMuscles == ["lats"])
            await engine.sync()
            #expect(try theirs() == plank().fields)
        }

        @Test(arguments: [nil, 503]) func refreshesAtOnceShareOneAnswer(failure: Int?) async throws {
            let engine = try await makeEngine()
            if let failure { server.withState { $0.failingRoutes["GET exercises"] = failure } }
            let before = server.requests.count { $0 == "GET /version" }
            server.gate.hold("GET /version")
            for result in await engine.refreshAtOnce(4, releasing: server.gate) {
                switch result {
                case .success: #expect(failure == nil)
                case let .failure(error): #expect(failure != nil && error is APIError)
                }
            }
            #expect(server.requests.count { $0 == "GET /version" } == before + 1)
        }

        /// Stopped between being asked for and its sync starting: clearing the cache would else
        /// send the changes it's discarding, and fill it again.
        @Test func aRefreshStoppedBeforeItsSyncStartsSendsAndReadsNothing() async throws {
            let engine = try await makeEngine()
            try await edit(engine) { $0.holdSeconds = 45 }
            let before = server.requests
            let result = try await engine.startRefreshThenStop()
            #expect(throws: CancellationError.self) { try result.get() }
            #expect(await engine.screenReads.running.isEmpty)
            #expect(server.requests == before)
            #expect(try await engine.store.pendingCount() == 1)
            try await engine.refreshExercises()  // and one after it goes as usual
            #expect(try theirs()?.holdSeconds == 45)
        }

        @Test func noRefreshStartsWhileTheyreBeingStopped() async throws {
            let engine = try await makeEngine()
            let before = server.requests
            let result = await engine.refreshWhileStopping()
            #expect(throws: CancellationError.self) { try result.get() }
            #expect(server.requests == before)
        }

        @Test func aRefreshStoppedByLoggingOutEndsAndTheNextOneReads() async throws {
            let engine = try await makeEngine()
            server.gate.hold("GET /version")
            let reading = Task { try await engine.refreshExercises() }
            await server.gate.arrival(of: "GET /version")
            let stopping = Task { await engine.cancelSyncs() }
            server.gate.release("GET /version")
            await stopping.value
            _ = await reading.result
            try await engine.refreshExercises()
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<CachedExercise>()) == 8)
        }
    }
}

private extension SyncEngine {
    /// With nothing in between: its task can't have begun.
    func startRefreshThenStop() async throws -> Result<Void, any Error> {
        let task = try startRead(.exercises)
        await cancelSyncs()
        return await task.result
    }

    func refreshWhileStopping() async -> Result<Void, any Error> {
        stoppingSyncs += 1
        defer { stoppingSyncs -= 1 }
        return await Task { try await refreshExercises() }.result
    }

    /// Asks this many times at once, the first held at the server until all have asked.
    func refreshAtOnce(_ count: Int, releasing gate: RequestGate) async -> [Result<Void, any Error>] {
        let tasks = (0..<count).map { _ in Task { try await refreshExercises() } }
        await gate.arrival(of: "GET /version")
        await Task { _ = screenReads.running.count }.value  // on this actor, after those before it
        gate.release("GET /version")
        var results: [Result<Void, any Error>] = []
        for task in tasks { results.append(await task.result) }
        return results
    }
}
