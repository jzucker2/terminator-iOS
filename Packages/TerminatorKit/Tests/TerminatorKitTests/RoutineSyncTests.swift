import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Routines in the cache and the outbox, and workouts logged from them, against the fake server.
    @Suite("Routines offline", .serialized)
    struct RoutineSyncTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient
        let today = DayKey(date: .now)

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
            server.withState {
                $0.workouts = []
                $0.serverTimeZone = TimeZone.current.identifier
            }
        }

        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            return SyncEngine(api: api, store: await SyncStore.make(container: container))
        }

        func rows() throws -> [CachedRoutine] {
            CachedRoutine.inOrder(try ModelContext(container).fetch(FetchDescriptor<CachedRoutine>(predicate: CachedRoutine.visible)))
        }
        func own() throws -> [CachedRoutine] { try rows().filter { !$0.isBuiltIn } }
        func row(_ name: String) throws -> CachedRoutine { try #require(try rows().first { $0.fields.name == name }) }
        func issues() throws -> [String] { try ModelContext(container).fetch(FetchDescriptor<SyncIssue>()).map(\.message) }
        func queued() throws -> Int { try ModelContext(container).fetchCount(FetchDescriptor<PendingOperation>()) }
        func onServer() -> [RoutineDTO] { server.withState { $0.routines } }
        func sent(_ method: String, _ path: String) -> [[String: Any]] {
            server.withState { $0.trainingSent }.filter { $0.route == "\(method) \(path)" }.compactMap {
                try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any]
            }
        }

        func entry(_ name: String, sets: [WorkoutSet] = [WorkoutSet(reps: 8)]) throws -> WorkoutEntry {
            let exercise = try #require(FakeTerminatorServer.sampleExercises.first { $0.fields.name == name })
            return WorkoutEntry(exerciseID: exercise.id, name: name, kind: exercise.kind, sets: sets)
        }

        /// One of the user's own exercises, since deleted, still in what's returned.
        func deletedExercise() -> WorkoutEntry {
            WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", exerciseDeleted: true, sets: [WorkoutSet(reps: 4)])
        }

        // MARK: Reading

        @Test func theyreListedAsTheServerDoes() async throws {
            for name in ["pull", "Arms"] { server.withState { $0.routines.append(RoutineDTO(id: UUID(), fields: .init(name: name))) } }
            let engine = try await makeEngine()
            try await engine.refreshRoutines()
            #expect(try rows().map(\.fields.name) == ["Arms", "pull", "Push day", "Leg day", "Evening wind-down"])
            server.withState { $0.routines.removeAll { $0.fields.name == "Arms" } }
            try await engine.refreshRoutines()
            #expect(try own().map(\.fields.name) == ["pull"])
            server.isOffline = true
            await #expect(throws: APIError.self) { try await engine.refreshRoutines() }
            #expect(try rows().count == 4)
        }

        // MARK: Changing

        @Test func addedChangedAndDeletedOfflineThenSent() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            let id = try await engine.addRoutine(RoutineFields(name: "  Arms ", entries: [try entry("Dumbbell Curl")]))
            #expect(try row("Arms").syncState == .pendingCreate)
            var fields = try row("Arms").fields
            fields.note = "Slowly"
            try await engine.updateRoutine(id, from: try row("Arms").fields, to: fields)
            server.isOffline = false
            await engine.sync()
            #expect(onServer().map(\.fields.note) == ["Slowly"] && onServer()[0].clientID == id.uuidString)
            #expect(try row("Arms").syncState == .synced && row("Arms").remoteID == onServer()[0].id)
            try await engine.deleteRoutine(id)
            await engine.sync()
            #expect(try onServer().isEmpty && own().isEmpty && queued() == 0 && issues().isEmpty)
        }

        @Test func oneNeverSentJustGoes() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            try await engine.deleteRoutine(try await engine.addRoutine(RoutineFields(name: "Arms")))
            #expect(try own().isEmpty && queued() == 0)
        }

        @Test func addedOnceThoughTheAnswerIsLost() async throws {
            let engine = try await makeEngine()
            let id = UUID()
            server.withState { $0.routines = [RoutineDTO(id: UUID(), fields: .init(name: "Arms"), clientID: id.uuidString)] }
            server.isOffline = true
            try await engine.addRoutine(RoutineFields(name: "Arms"), localID: id)
            try await engine.addRoutine(RoutineFields(name: "Arms"), localID: id)  // Save tapped twice
            server.isOffline = false
            try await engine.refreshRoutines()
            #expect(try onServer().count == 1 && own().count == 1 && queued() == 0)
        }

        @Test func aPullKeepsWhatsStillQueued() async throws {
            server.withState { $0.routines = [RoutineDTO(id: UUID(), fields: .init(name: "Arms", note: "Old"))] }
            let engine = try await makeEngine()
            try await engine.refreshRoutines()
            var fields = try row("Arms").fields
            fields.note = "Mine"
            try await engine.store.updateRoutine(try row("Arms").localID, from: try row("Arms").fields, to: fields)
            server.withState { $0.routines[0].fields.name = "Web's" }
            try await engine.store.applyRoutines(onServer())
            #expect(try row("Web's").fields.note == "Mine" && row("Web's").syncState == .pendingUpdate)
            try await engine.store.applyRoutines([])  // deleted elsewhere: the change goes on to say so
            #expect(try own().count == 1)
            server.withState { $0.routines = [] }
            await engine.sync()
            #expect(try own().isEmpty && issues().count == 1)
        }

        @Test(arguments: ["POST routines", "PATCH routines/", "DELETE routines/"]) func aRefusedChangeIsUndone(route: String) async throws {
            server.withState { $0.routines = [RoutineDTO(id: UUID(), fields: .init(name: "Arms"))] }
            let engine = try await makeEngine()
            try await engine.refreshRoutines()
            server.withState { $0.failingRoutes[route] = 422 }
            let id = try row("Arms").localID
            switch route.prefix(4) {
            case "POST": try await engine.store.addRoutine(RoutineFields(name: "Legs"))
            case "PATC": try await engine.store.updateRoutine(id, from: .init(name: "Arms"), to: .init(name: "Legs"))
            default: try await engine.store.deleteRoutine(id)
            }
            await engine.sync()
            #expect(try own().map(\.fields.name) == ["Arms"] && row("Arms").syncState == .synced)
            #expect(try issues().count == 1 && queued() == 0)
        }

        @Test func aBuiltInOneIsOnlyCopied() async throws {
            let engine = try await makeEngine()
            try await engine.refreshRoutines()
            let built = try row("Leg day")
            await #expect(throws: RoutineRules.builtIn) { try await engine.deleteRoutine(built.localID) }
            await #expect(throws: RoutineRules.builtIn) {
                try await engine.updateRoutine(built.localID, from: built.fields, to: .init(name: "Mine"))
            }
            try await engine.addRoutine(built.fields)
            await engine.sync()
            #expect(onServer().map(\.fields.entries.count) == [2])
            #expect(try rows().filter { $0.fields.name == "Leg day" }.map(\.isBuiltIn) == [false, true])
        }

        @Test func theMostAUserCanHave() async throws {
            server.withState { state in
                state.routines = (1..<RoutineRules.maxPerUser).map { RoutineDTO(id: UUID(), fields: .init(name: "\($0)")) }
            }
            let engine = try await makeEngine()
            try await engine.refreshRoutines()
            try await engine.addRoutine(RoutineFields(name: "The last"))
            await #expect(throws: RoutineRules.tooMany) { try await engine.addRoutine(RoutineFields(name: "Too many")) }
            await engine.sync()
            #expect(onServer().count == RoutineRules.maxPerUser)
            try await engine.deleteRoutine(try row("1").localID)
            try await engine.addRoutine(RoutineFields(name: "Room again"))
        }

        @Test func whatTheServerWouldRefuse() throws {
            func refused(_ fields: RoutineFields) -> String? {
                do { _ = try RoutineRules.validated(fields) } catch { return error.message }
                return nil
            }
            let sets = { Array(repeating: WorkoutSet(reps: 1), count: $0) }
            #expect(refused(.init(name: " \n")) == "Give it a name.")
            #expect(refused(.init(name: String(repeating: "a", count: 100))) == nil)
            #expect(refused(.init(name: String(repeating: "a", count: 101))) != nil)
            #expect(refused(.init(name: "A", note: String(repeating: "a", count: 2000))) == nil)
            #expect(refused(.init(name: "A", note: String(repeating: "a", count: 2001))) != nil)
            #expect(refused(.init(name: "A", entries: Array(repeating: try entry("Plank"), count: 50))) == nil)
            #expect(refused(.init(name: "A", entries: Array(repeating: try entry("Plank"), count: 51))) != nil)
            #expect(refused(.init(name: "A", entries: [try entry("Plank", sets: sets(20))])) == nil)
            #expect(refused(.init(name: "A", entries: [try entry("Plank", sets: sets(21))]))?.hasPrefix("Plank: ") == true)
            #expect(refused(.init(name: "A", entries: [try entry("Plank", sets: [WorkoutSet(weightKg: 5)])])) != nil)
        }

        // MARK: Workouts from routines, and routines from workouts

        @Test func aWorkoutFromOneIsSentAsItWasSavedHere() async throws {
            let engine = try await makeEngine()
            try await engine.refreshRoutines()
            let routine = try row("Leg day")
            try await engine.addWorkout(
                WorkoutFields(name: "Leg day", doneOn: today, entries: routine.fields.entries), fromRoutine: routine.localID
            )
            await engine.sync()
            let body = try #require(sent("POST", "workouts").last)
            #expect(body["routine_id"] == nil && (body["entries"] as? [Any])?.count == 2)
            #expect(sent("PATCH", "workouts").isEmpty)
        }

        @Test(arguments: [false, true]) func oneWithADeletedExerciseIsCopiedThenMadeAsSaved(knowsItsDeleted: Bool) async throws {
            var gone = deletedExercise()
            let id = UUID()
            server.withState { $0.routines = [RoutineDTO(id: id, fields: .init(name: "Sleds", entries: [gone]))] }
            let engine = try await makeEngine()
            try await engine.refreshExercises()
            try await engine.refreshRoutines()
            var entries = try row("Sleds").fields.entries
            #expect(entries[0].exerciseDeleted)
            entries[0].sets = [WorkoutSet(reps: 9)]
            entries[0].exerciseDeleted = knowsItsDeleted  // or deleted since the routine was read
            gone = entries[0]
            try await engine.addWorkout(WorkoutFields(name: "Mine", doneOn: today, entries: [gone]), fromRoutine: id)
            await engine.sync()
            let stored = server.withState { $0.workouts }
            #expect(stored.map(\.fields.entries.first?.sets) == [[WorkoutSet(reps: 9)]] && stored[0].fields.name == "Mine")
            #expect(sent("POST", "workouts").last?["routine_id"] as? String == id.uuidString)
            #expect(try issues().isEmpty && queued() == 0)
        }

        @Test func aRoutineAndAWorkoutFromItBothOffline() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            let exercise = try await engine.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
            let entry = WorkoutEntry(exerciseID: exercise, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 3)])
            let routine = try await engine.addRoutine(RoutineFields(name: "Arms", entries: [entry]))
            try await engine.addWorkout(WorkoutFields(doneOn: today, entries: [entry]), fromRoutine: routine)
            server.isOffline = false
            await engine.sync()
            let made = try #require(server.withState { $0.exercises.all.first { $0.fields.name == "Mine" } })
            #expect(onServer().first?.fields.entries.first?.exerciseID == made.id)
            #expect(server.withState { $0.workouts.first?.fields.entries.first?.exerciseID } == made.id)
            #expect(try issues().isEmpty)
        }

        @Test func aWorkoutWithADeletedExerciseSavedAsARoutine() async throws {
            let workout = WorkoutDTO(
                id: UUID(), fields: WorkoutFields(doneOn: today, entries: [deletedExercise(), try entry("Plank")]), createdAt: .now
            )
            server.withState { $0.workouts = [workout] }
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            let cached = try #require(try ModelContext(container).fetch(CachedWorkout.latestFirst).first)
            var fields = RoutineFields(name: "Sleds", entries: cached.fields.entries)
            fields.entries.removeLast()
            try await engine.addRoutine(fields, fromWorkout: cached.localID)
            await engine.sync()
            #expect(onServer().map { $0.fields.entries.map(\.name) } == [["Sled"]])
            let body = try #require(sent("POST", "routines").last)
            #expect(body["workout_id"] as? String == workout.id.uuidString && body["entries"] == nil)
            #expect(try issues().isEmpty)
        }

        @Test func aWorkoutFromARoutineThatsGoneIsKeptToPutRight() async throws {
            let engine = try await makeEngine()
            let (id, sled) = (UUID(), deletedExercise())
            try await engine.store.applyRoutines([RoutineDTO(id: id, fields: .init(name: "Sleds", entries: [sled]))])
            try await engine.addWorkout(WorkoutFields(doneOn: today, entries: [sled]), fromRoutine: id)
            await engine.sync()
            let kept = try #require(try ModelContext(container).fetch(CachedWorkout.latestFirst).first)
            #expect(kept.refusal == "That isn't one of your routines.")
            #expect(try queued() == 0)
        }

        @Test func aVersion19StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID(), fields = WorkoutFields(name: "Legs", doneOn: today)
            do {
                let schema = Schema(versionedSchema: SchemaV19.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: .addWorkout(localID: id, fields: fields)))
                context.insert(try CachedWorkout(localID: id, fields: fields))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation == .addWorkout(localID: id, fields: fields))
            #expect(try migrated.fetchCount(FetchDescriptor<CachedWorkout>()) == 1)
            #expect(try migrated.fetchCount(FetchDescriptor<CachedRoutine>()) == 0)
        }

        /// As 0.48.0 queued them, before a workout could name its routine or the rotation its routines.
        @Test func changesQueuedByTheVersionBeforeAreRead() throws {
            let id = UUID()
            let workout = """
                {"addWorkout": {"localID": "\(id.uuidString)", "fields": {"doneOn": "2026-12-01", "entries": []}}}
                """
            let rotation = """
                {"setRotation": {"rules": {"days": [["A"], ["B"]], "show_on_home": true, "paused": []}}}
                """
            let decoder = JSONCoding.makeDecoder()
            #expect(try decoder.decode(OutboxOperation.self, from: Data(workout.utf8))
                == .addWorkout(localID: id, fields: WorkoutFields(doneOn: DayKey(rawValue: "2026-12-01")!)))
            #expect(try decoder.decode(OutboxOperation.self, from: Data(rotation.utf8)) == .setRotation(rules: .init(days: [["A"], ["B"]])))
        }
    }
}
