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

        @Test(arguments: [(1, 8), (2, 4), (3, 3), (7, 2), (8, 1), (9, 1), (500, 1)])
        func theLibraryIsReadWholeInPages(of size: Int, pages: Int) async throws {
            _ = try await makeEngine(pageSize: size)
            #expect(Set(try rows().map(\.name)) == Set(FakeTerminatorServer.sampleExercises.map(\.fields.name)))
            #expect(asked("GET exercises") == pages)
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
            #expect(asked("GET exercises") == 3)
            try await engine.refreshExercises()
            #expect(asked("GET exercises") == 5)  // the user's own, and those they changed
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
            case oneDeletedAndOneAdded
            /// Goes past the end of the page read, so it comes twice.
            case oneRenamedToLater
            /// The library's, by the user's name for it, goes back to its own.
            case oneUndone
        }

        /// None of the others is missed or comes twice, and the sync after has the one that moved.
        @Test(arguments: Move.allCases, [1, 2, 3, 4]) func aListThatMovesWhileItsRead(move: Move, size: Int) async throws {
            let engine = try await makeEngine(pageSize: size, read: false)
            let (first, second) = (addOnTheWeb("Aaa"), addOnTheWeb("Aab"))
            var squat = try onServer("Barbell Squat")
            (squat.source, squat.fields.name) = ("customized", "Aac")
            server.withState { [squat] in $0.exercises.theirs[squat.id] = squat }
            await engine.sync()  // the cursor from before
            server.withState { [squat] state in
                state.exercises.afterPage = { exercises in
                    exercises.afterPage = nil  // once
                    switch move {
                    case .oneDeleted: exercises.theirs[first] = nil
                    case .oneDeletedAndOneAdded:
                        exercises.theirs[first] = nil
                        let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Zzz"))
                        exercises.theirs[added.id] = added
                    case .oneRenamedToLater: exercises.theirs[second]?.fields.name = "Zzz"
                    case .oneUndone: exercises.theirs[squat.id] = nil
                    }
                }
            }
            try await engine.refreshExercises()
            await engine.sync()
            let expected = server.withState { $0.exercises.all.map(\.fields.name) }
            #expect(try rows().map(\.name).sorted() == expected.sorted())
        }

        /// One is added before the rest at every page: it's still read to the end, once.
        @Test func aListThatNeverHoldsStillIsReadToItsEnd() async throws {
            let engine = try await makeEngine(pageSize: 4, read: false)
            server.withState { state in
                state.exercises.afterPage = { exercises in
                    let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Aaa"))
                    exercises.theirs[added.id] = added
                }
            }
            try await engine.refreshExercises()
            #expect(asked("GET exercises") == 2)
            #expect(try rows().count == 8)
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
