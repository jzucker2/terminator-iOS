import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Reading the library and the user's own from the fake server, also as they change on it.
    @Suite("Reading exercises and yoga poses", .serialized)
    struct ExerciseReadingTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func makeEngine(pageSize: Int = 500, read: Bool = true) async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            var limits = SyncEngine.Limits()
            limits.exercisePageSize = pageSize
            let engine = SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits)
            if read { try await engine.refreshExercises() }
            return engine
        }

        func rows() throws -> [CachedExercise] { try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()) }
        func row(_ name: String) throws -> CachedExercise? { try rows().first { $0.name == name } }
        func asked(_ line: String) -> Int { server.requests.count { $0 == line } }
        func onServer(_ name: String) throws -> ExerciseDTO {
            try #require(server.withState { $0.exercises.all.first { $0.fields.name == name } })
        }

        /// On the store, so no sync of its own is sending while the test looks or changes it again.
        func edit(_ engine: SyncEngine, _ row: CachedExercise, _ change: (inout ExerciseFields) -> Void) async throws {
            var fields = row.fields
            change(&fields)
            try await engine.store.updateExercise(row.localID, from: row.fields, to: fields)
        }

        /// The user's own, as if added on the web.
        @discardableResult
        func addOnTheWeb(_ name: String) -> UUID {
            let item = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: name))
            server.withState { $0.exercises.theirs[item.id] = item }
            return item.id
        }

        @Test(arguments: [(2, 7), (3, 4), (4, 3), (7, 2), (8, 1), (9, 1), (500, 1)])
        func theLibraryIsReadWholeInPages(of size: Int, pages: Int) async throws {
            _ = try await makeEngine(pageSize: size)
            #expect(Set(try rows().map(\.name)) == Set(FakeTerminatorServer.sampleExercises.map(\.fields.name)))
            // Each but the first begins with the last before it; then the two counts.
            #expect(asked("GET exercises") == pages + 2)
            #expect(try rows().allSatisfy { $0.syncState == .synced && $0.serverData == nil })
            for item in FakeTerminatorServer.sampleExercises { #expect(try row(item.fields.name)?.fields == item.fields) }
        }

        @Test func anOrdinarySyncDoesntReadThem() async throws {
            let engine = try await makeEngine(read: false)
            await engine.sync()
            #expect(asked("GET exercises") == 0)
            #expect(try rows().isEmpty)
        }

        @Test func theLibraryIsReadAgainOnlyForANewServerVersion() async throws {
            let engine = try await makeEngine(pageSize: 3)
            #expect(asked("GET exercises") == 6)
            try await engine.refreshExercises()
            #expect(asked("GET exercises") == 10)  // the user's own, those they changed, and the two counts
            server.withState {
                $0.serverVersion = "0.99.0"
                $0.exercises.library.removeAll { $0.fields.name == "Plank" }
            }
            try await engine.refreshExercises()
            #expect(try rows().count == 7)
            #expect(try row("Plank") == nil)
        }

        @Test func whatChangedOnTheWebComesWithARefresh() async throws {
            let engine = try await makeEngine()
            addOnTheWeb("Sled push")
            let squat = try onServer("Barbell Squat")
            var changed = squat
            changed.source = "customized"
            changed.fields.cues = ["Seat at 4"]
            server.withState { [changed] in $0.exercises.theirs[squat.id] = changed }
            try await engine.refreshExercises()
            #expect(try row("Sled push")?.source == "own")
            #expect(try row("Barbell Squat")?.source == "customized")
            #expect(try row("Barbell Squat")?.fields.cues == ["Seat at 4"])

            server.withState { $0.exercises.theirs = [:] }  // deleted, and undone, on the web
            try await engine.refreshExercises()
            #expect(try row("Sled push") == nil)
            #expect(try row("Barbell Squat")?.source == "library")
            #expect(try row("Barbell Squat")?.fields == squat.fields)
        }

        @Test func offlineItSaysSoAndKeepsWhatsThere() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            await #expect(throws: APIError.self) { try await engine.refreshExercises() }
            #expect(try rows().count == 8)
            server.isOffline = false
            try await engine.refreshExercises()
        }

        @Test func aReadThatFailsIsReportedAndDoesntStopTheSync() async throws {
            let engine = try await makeEngine(read: false)
            server.withState { $0.failingRoutes["GET exercises"] = 503 }
            await #expect(throws: APIError.self) { try await engine.refreshExercises() }
            #expect(await engine.sync().outcome == .succeeded)
            #expect(try rows().isEmpty)
            server.withState { $0.failingRoutes = [:] }
            try await engine.refreshExercises()
            #expect(try rows().count == 8)
        }

        /// What's done on the web between two pages, to the user's own two (first in the list).
        enum Move: CaseIterable {
            case oneDeleted
            /// As many as before, so no count shows it.
            case oneDeletedAndOneAdded
            /// And the last of the page read is in the same place, by a new name: one of the
            /// library's has gone past it.
            case theLastReadRenamedToo
        }

        @Test(arguments: Move.allCases, [2, 3, 4]) func aListThatMovesWhileItsReadIsReadAgain(move: Move, size: Int) async throws {
            let (first, second) = (addOnTheWeb("Aaa"), addOnTheWeb("Aab"))
            server.withState { state in
                state.exercises.afterPage = { exercises in
                    exercises.afterPage = nil  // once
                    exercises.theirs[first] = nil
                    if move == .oneDeleted { return }
                    let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Zzz"))
                    exercises.theirs[added.id] = added
                    if move == .theLastReadRenamedToo { exercises.theirs[second]?.fields.name = "Bb" }
                }
            }
            _ = try await makeEngine(pageSize: size)
            let expected = server.withState { $0.exercises.all.map(\.fields.name) }
            #expect(try rows().map(\.name).sorted() == expected.sorted())
        }

        /// One of the library's, changed, goes back to its own name and past the last row read, which
        /// is just as it was. It's then the library's, so reading the user's own wouldn't find it.
        @Test func anUndoOnTheWebWhileItsReadLeavesNoneOut() async throws {
            let first = addOnTheWeb("Aaa")
            var squat = try onServer("Barbell Squat")
            squat.source = "customized"
            squat.fields.name = "Cz"
            server.withState { [squat] state in
                state.exercises.theirs[squat.id] = squat
                state.exercises.afterPage = { exercises in
                    exercises.afterPage = nil  // once
                    exercises.theirs[first] = nil
                    exercises.theirs[squat.id] = nil
                    let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Zzz"))
                    exercises.theirs[added.id] = added
                }
            }
            _ = try await makeEngine(pageSize: 2)
            let expected = server.withState { $0.exercises.all.map(\.fields.name) }
            #expect(try rows().map(\.name).sorted() == expected.sorted())
        }

        /// However it came to be missing.
        @Test func oneOfTheLibrarysMissingHereIsFoundByTheNextRefresh() async throws {
            let engine = try await makeEngine()
            try await edit(engine, try #require(try row("Tree Pose"))) { $0.holdSeconds = 45 }
            let context = ModelContext(container)
            try context.delete(model: CachedExercise.self, where: #Predicate { $0.name == "Plank" })
            try context.save()
            #expect(try row("Plank") == nil)
            try await engine.refreshExercises()
            #expect(try row("Plank")?.source == "library")
            #expect(try row("Tree Pose")?.fields.holdSeconds == 45)
            #expect(try rows().count == 8)
        }

        @Test func aListThatNeverHoldsStillIsGivenUpAndKeepsWhatsThere() async throws {
            let engine = try await makeEngine(pageSize: 4)
            server.withState { state in
                state.serverVersion = "0.99.0"
                state.exercises.afterPage = { exercises in
                    let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Aaa"))
                    exercises.theirs[added.id] = added
                }
            }
            let before = asked("GET exercises")
            await #expect(throws: APIError.self) { try await engine.refreshExercises() }
            #expect(asked("GET exercises") == before + 6)  // two pages, three times
            #expect(try rows().count == 8)
            #expect(try await engine.store.exerciseLibraryVersion() != "0.99.0")
        }

        @Test func loggingOutForgetsThem() async throws {
            let engine = try await makeEngine()
            await engine.cancelSyncs()
            try await engine.store.wipe()
            #expect(try rows().isEmpty)
            #expect(try await engine.store.exerciseLibraryVersion() == nil)
        }
    }
}
