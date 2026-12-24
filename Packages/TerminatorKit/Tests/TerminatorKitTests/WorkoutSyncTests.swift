import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Workouts in the cache and the outbox, against the fake server.
    @Suite("Workouts offline", .serialized)
    struct WorkoutSyncTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient
        let today = DayKey(date: .now)

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
            server.withState {
                $0.workouts = []
                $0.serverTimeZone = TimeZone.current.identifier  // so today is the same on both
            }
        }

        func makeEngine(pageSize: Int = 100, isLoggedIn: Bool = false) async throws -> SyncEngine {
            if !isLoggedIn {
                try await api.logIn(
                    server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                    device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
                )
            }
            var limits = SyncEngine.Limits()
            limits.workoutPageSize = pageSize
            return SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits)
        }

        func rows() throws -> [CachedWorkout] { try ModelContext(container).fetch(CachedWorkout.latestFirst) }
        func names() throws -> [String?] { try rows().map(\.fields.name) }
        func row(_ name: String) throws -> CachedWorkout { try #require(try rows().first { $0.fields.name == name }) }
        func issues() throws -> [String] { try ModelContext(container).fetch(FetchDescriptor<SyncIssue>()).map(\.message) }
        func queued() throws -> Int { try ModelContext(container).fetchCount(FetchDescriptor<PendingOperation>()) }
        func onServer() -> [WorkoutDTO] { server.withState { $0.workouts } }

        func day(_ ago: Int) -> DayKey { DayKey(date: .now.addingTimeInterval(-Double(ago) * 86400)) }
        func entry(_ name: String, _ sets: [WorkoutSet] = [WorkoutSet(reps: 5, weightKg: 60)]) throws -> WorkoutEntry {
            let exercise = try #require(FakeTerminatorServer.sampleExercises.first { $0.fields.name == name })
            return WorkoutEntry(exerciseID: exercise.id, name: name, kind: exercise.kind, sets: sets)
        }

        @discardableResult
        func addOnTheWeb(_ name: String, daysAgo: Int = 1, activityID: UUID? = nil) -> UUID {
            let made = WorkoutDTO(
                id: UUID(), fields: WorkoutFields(name: name, doneOn: day(daysAgo), activityID: activityID), createdAt: .now
            )
            server.withState { $0.workouts.append(made) }
            return made.id
        }

        func edit(_ engine: SyncEngine, _ row: CachedWorkout, _ change: (inout WorkoutFields) -> Void) async throws {
            var fields = row.fields
            change(&fields)
            try await engine.store.updateWorkout(row.localID, from: row.fields, to: fields)
        }

        // MARK: Reading

        @Test(arguments: [1, 2, 3, 4, 5, 100]) func allAreReadInPagesAsTheListScrolls(pageSize: Int) async throws {
            // Two on one day, whatever page they fall across.
            for (name, ago) in [("A", 1), ("B", 2), ("C", 2), ("D", 3), ("E", 40)] { addOnTheWeb(name, daysAgo: ago) }
            let engine = try await makeEngine(pageSize: pageSize)
            var hasOlder = try await engine.refreshWorkouts()
            #expect(hasOlder == (pageSize < 5))
            for _ in 0..<10 where hasOlder { hasOlder = try await engine.loadOlderWorkouts() }
            #expect(!hasOlder)
            #expect(try Set(names()) == ["A", "B", "C", "D", "E"] && rows().count == 5)
            let asked = server.requests.count
            #expect(try await engine.loadOlderWorkouts() == false)
            #expect(server.requests.count == asked)  // nothing older: not asked
        }

        @Test func oneDeletedOnTheWebGoesOnceItsDaysAreRead() async throws {
            let recent = addOnTheWeb("Recent", daysAgo: 1)
            addOnTheWeb("Kept", daysAgo: 2)
            let old = addOnTheWeb("Old", daysAgo: 3)
            addOnTheWeb("Oldest", daysAgo: 4)
            let engine = try await makeEngine(pageSize: 1)
            while try await engine.hasOlderWorkouts() || rows().isEmpty {
                _ = try rows().isEmpty ? await engine.refreshWorkouts() : await engine.loadOlderWorkouts()
            }
            #expect(try rows().count == 4)
            server.withState { $0.workouts.removeAll { [recent, old].contains($0.id) } }
            try await engine.refreshWorkouts()
            #expect(try names() == ["Kept", "Old", "Oldest"])  // older than what's been read again
            while try await engine.loadOlderWorkouts() {}
            #expect(try names() == ["Kept", "Oldest"])
            server.withState { $0.workouts = [] }
            try await engine.refreshWorkouts()
            #expect(try rows().isEmpty)
        }

        @Test func anActivitysIsReadOnItsOwn() async throws {
            let activity = try #require(server.withState { $0.activities.first }).id
            let id = addOnTheWeb("Gym", activityID: activity)
            addOnTheWeb("Another")
            let engine = try await makeEngine()
            try await engine.refreshWorkout(ofActivity: activity)
            #expect(try names() == ["Gym"])
            // Detached on the web, then deleted there.
            server.withState { state in
                for index in state.workouts.indices { state.workouts[index].fields.activityID = nil }
            }
            try await engine.refreshWorkout(ofActivity: activity)
            #expect(try row("Gym").activityID == nil)
            server.withState { state in
                for index in state.workouts.indices where state.workouts[index].id == id {
                    state.workouts[index].fields.activityID = activity
                }
            }
            try await engine.refreshWorkouts()
            server.withState { $0.workouts.removeAll { $0.id == id } }
            try await engine.refreshWorkout(ofActivity: activity)
            #expect(try names() == ["Another"])
        }

        @Test func offlineItSaysSoAndKeepsWhatsThere() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            server.isOffline = true
            await #expect(throws: APIError.self) { try await engine.refreshWorkouts() }
            #expect(try names() == ["A"])
        }

        /// A screen's read that fails doesn't fail another's, asked for at the same time.
        @Test func eachReadHasItsOwnAnswer() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            server.withState { $0.failingRoutes["GET exercises"] = 503 }
            let exercises = Task { try await engine.refreshExercises() }
            async let workouts = engine.refreshWorkouts()
            await #expect(throws: APIError.self) { try await exercises.value }
            #expect(try await workouts == false)
            #expect(try names() == ["A"])
        }

        // MARK: Adding

        @Test func oneLoggedOfflineIsSentLater() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            let sets = [WorkoutSet(reps: 5, weightKg: 61.23496995), WorkoutSet(durationSeconds: 60)]
            let fields = WorkoutFields(name: " Push  day ", doneOn: today, note: " ", entries: [try entry("Push-Up", sets)])
            let id = try await engine.addWorkout(fields)
            #expect(try row("Push day").syncState == .pendingCreate)
            server.isOffline = false
            await engine.sync()
            let sent = try #require(onServer().first)
            #expect(sent.clientID == id.uuidString && sent.fields.entries.first?.sets == sets)
            #expect(try row("Push day").syncState == .synced && row("Push day").remoteID == sent.id)
            #expect(try row("Push day").fields.note == nil)
        }

        /// Stored and its answer lost, then sent again, with a refresh in between or not.
        @Test(arguments: [false, true]) func anAddSentTwiceIsStoredOnce(readBetween: Bool) async throws {
            let engine = try await makeEngine()
            let fields = WorkoutFields(name: "A", doneOn: today)
            let id = try await engine.store.addWorkout(fields)
            _ = try await api.send(API.addWorkout(fields, clientID: id))
            if readBetween {
                try await engine.store.applyWorkouts(onServer(), upTo: nil, isLast: true)
                #expect(try row("A").syncState == .synced && queued() == 0)  // found there: its add is done
            }
            try await engine.store.addWorkout(fields, localID: id)  // Save tapped twice
            await engine.sync()
            try await engine.refreshWorkouts()
            #expect(onServer().count == 1)
            #expect(try rows().count == 1 && row("A").syncState == .synced)
        }

        /// An exercise and a workout with it, both made offline: it's sent by the server's id.
        @Test func oneWithAnExerciseMadeOfflineIsSentAfterIt() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            let exercise = try await engine.addExercise(kind: "exercise", ExerciseFields(name: "Sled push"))
            let made = WorkoutEntry(exerciseID: exercise, name: "Sled push", kind: "exercise", sets: [WorkoutSet(reps: 5)])
            try await engine.addWorkout(WorkoutFields(name: "A", doneOn: today, entries: [made]))
            server.isOffline = false
            await engine.sync()
            let theirs = try #require(server.withState { $0.exercises.theirs.values.first })
            #expect(theirs.id != exercise)
            #expect(onServer().first?.fields.entries.first?.exerciseID == theirs.id)
            #expect(try issues().isEmpty)
        }

        @Test func aRefusedOneIsKeptWithWhyAndCanBePutRight() async throws {
            let engine = try await makeEngine()
            let activity = try #require(server.withState { $0.activities.first }).id
            server.isOffline = true
            try await engine.addWorkout(WorkoutFields(name: "Mine", doneOn: today, activityID: activity, entries: [try entry("Plank")]))
            try await edit(engine, try row("Mine")) { $0.note = "Later" }
            addOnTheWeb("Theirs", activityID: activity)
            server.isOffline = false
            await engine.sync()
            let refused = try row("Mine")
            #expect(refused.refusal == "That activity has a workout already: change that one.")
            #expect(refused.fields.note == "Later" && refused.fields.entries.count == 1)
            #expect(try queued() == 0)
            #expect(try await engine.store.unsentCount() == 1)  // clearing the phone would lose it
            #expect(try issues().first?.hasPrefix("Couldn't save a workout: ") == true)
            #expect(try issues().first?.contains("Mine") == false)
            try await engine.refreshWorkouts()  // and a refresh leaves it
            #expect(try row("Mine").refusal != nil)

            try await edit(engine, refused) { $0.activityID = nil }
            #expect(try row("Mine").refusal == nil)
            await engine.sync()
            #expect(try row("Mine").syncState == .synced)
            #expect(onServer().first { $0.fields.name == "Mine" }?.fields.note == "Later")
        }

        /// Given up on after errors though the server had stored it: what's put right still arrives.
        @Test func oneGivenUpOnButStoredTakesTheLaterEdit() async throws {
            let engine = try await makeEngine()
            let fields = WorkoutFields(name: "A", doneOn: today)
            let id = try await engine.store.addWorkout(fields)
            _ = try await api.send(API.addWorkout(fields, clientID: id))
            let operation = try #require(try await engine.store.pendingOperations().first)
            try await engine.store.fail(operation.id, message: "gave up")
            try await edit(engine, try row("A")) { $0.name = "B" }
            await engine.sync()
            #expect(onServer().map(\.fields.name) == ["B"])
            #expect(try names() == ["B"])
        }

        @Test func aRefusedOneCanBeDeleted() async throws {
            let engine = try await makeEngine()
            server.withState { $0.failingRoutes["POST workouts"] = 422 }
            let id = try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today))
            await engine.sync()
            #expect(try row("A").refusal != nil)
            try await engine.deleteWorkout(id)
            #expect(try rows().isEmpty && queued() == 0)
        }

        @Test func whatTheServerWouldRefuseIsntQueued() async throws {
            let engine = try await makeEngine()
            let activity = try #require(server.withState { $0.activities.first }).id
            try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today, activityID: activity))
            await #expect(throws: WorkoutRules.Problem.activityTaken) {
                try await engine.store.addWorkout(WorkoutFields(doneOn: today, activityID: activity))
            }
            await #expect(throws: WorkoutRules.Problem.self) { try await engine.store.addWorkout(WorkoutFields(doneOn: day(-2))) }
            #expect(try queued() == 1)
        }

        // MARK: Changing

        @Test func anEditSendsOnlyWhatChangedAndKeepsTheWebs() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            server.isOffline = true
            let squat = try entry("Barbell Squat")
            try await edit(engine, try row("A")) { $0.entries = [squat] }
            try await edit(engine, try row("A")) { $0.note = "Mine" }
            #expect(try queued() == 1)  // both, as one
            server.withState { $0.workouts[0].fields.name = "Web's" }
            server.isOffline = false
            await engine.sync()
            let sent = try #require(onServer().first).fields
            #expect(sent.name == "Web's" && sent.note == "Mine" && sent.entries.count == 1)
            #expect(try row("Web's").syncState == .synced)
        }

        @Test func anOlderEditLeftQueuedDoesntOverwriteANewerOne() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            try await edit(engine, try row("A")) { $0.name = "First" }
            let oldest = try #require(try await engine.store.pendingOperations().first)
            _ = try await engine.store.beginSending(oldest.id)
            try await edit(engine, try row("First")) { $0.name = "Second" }
            await engine.store.endSending()
            try await edit(engine, try row("Second")) { $0.note = "N" }
            await engine.sync()
            #expect(onServer().first?.fields.name == "Second" && onServer().first?.fields.note == "N")
        }

        @Test func aRefusedEditIsUndone() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            server.withState { $0.failingRoutes["PATCH workouts/"] = 422 }
            try await edit(engine, try row("A")) { $0.name = "B" }
            await engine.sync()
            #expect(try names() == ["A"] && row("A").syncState == .synced)
            #expect(try issues().first?.hasPrefix("Couldn't change a workout") == true)
        }

        @Test func anEditOfOneDeletedOnTheWebRemovesIt() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            server.withState { $0.workouts = [] }
            try await edit(engine, try row("A")) { $0.name = "B" }
            await engine.sync()
            #expect(try rows().isEmpty && queued() == 0)
        }

        @Test func aRefreshKeepsAnEditStillWaiting() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            try await edit(engine, try row("A")) { $0.name = "B" }
            try await engine.store.applyWorkouts(onServer(), upTo: nil, isLast: true)
            #expect(try names() == ["B"])
            try await engine.store.applyWorkouts([], upTo: nil, isLast: true)
            #expect(try names() == ["B"])
        }

        // MARK: Deleting

        @Test func oneDeletedOfflineIsHiddenAtOnceAndDeletedLater() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            server.isOffline = true
            try await engine.deleteWorkout(try row("A").localID)
            #expect(try rows().isEmpty)
            server.isOffline = false
            await engine.sync()
            #expect(onServer().isEmpty)
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<CachedWorkout>()) == 0)
        }

        @Test func aRefusedDeleteBringsItBack() async throws {
            addOnTheWeb("A")
            let engine = try await makeEngine()
            try await engine.refreshWorkouts()
            server.withState { $0.failingRoutes["DELETE workouts/"] = 403 }
            try await engine.store.deleteWorkout(try row("A").localID)
            await engine.sync()
            #expect(try names() == ["A"] && row("A").syncState == .synced)
        }

        @Test(arguments: [201, 422]) func oneDeletedWhileItsAddIsBeingSentGoes(answer: Int) async throws {
            let engine = try await makeEngine()
            if answer != 201 { server.withState { $0.failingRoutes["POST workouts"] = answer } }
            server.gate.hold("POST workouts")
            let id = try await engine.addWorkout(WorkoutFields(name: "A", doneOn: today))
            await server.gate.arrival(of: "POST workouts")
            try await engine.deleteWorkout(id)
            server.gate.release("POST workouts")
            await engine.sync()
            #expect(onServer().isEmpty)
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<CachedWorkout>()) == 0)
            #expect(try queued() == 0)
        }

        @Test func aVersion18StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let change = OutboxOperation.addExercise(localID: UUID(), kind: "exercise", fields: ExerciseFields(name: "Mine"))
            do {
                let schema = Schema(versionedSchema: SchemaV18.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: change))
                context.insert(try CachedExercise(dto: FakeTerminatorServer.sampleExercises[0]))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation == change)
            #expect(try migrated.fetchCount(FetchDescriptor<CachedExercise>()) == 1)
            #expect(try migrated.fetchCount(FetchDescriptor<CachedWorkout>()) == 0)
        }
    }
}
