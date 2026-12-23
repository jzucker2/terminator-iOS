import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Exercises, workouts and routines kept up to date by each sync (`GET /changes`, the server's
    /// 0.96.0), against the fake server.
    @Suite("Exercises, workouts and routines with each sync", .serialized)
    struct TrainingChangesTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient
        let cursors = ChangesCursors.inMemory()

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
            server.withState { $0.workouts = [] }
        }

        func makeEngine(pageSize: Int = 100) async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            var limits = SyncEngine.Limits()
            limits.workoutPageSize = pageSize
            return SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits, cursors: cursors)
        }

        func fetch<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
            try ModelContext(container).fetch(FetchDescriptor<Model>())
        }
        func workouts() throws -> [String] { try fetch(CachedWorkout.self).compactMap(\.fields.name).sorted() }
        func exercise(_ name: String) throws -> CachedExercise? { try fetch(CachedExercise.self).first { $0.name == name } }
        func sample(_ name: String) throws -> ExerciseDTO {
            try #require(FakeTerminatorServer.sampleExercises.first { $0.fields.name == name })
        }

        /// The requests a sync sent.
        func requests(during sync: () async throws -> Void) async rethrows -> [String] {
            let before = server.requests.count
            try await sync()
            return Array(server.requests.dropFirst(before))
        }

        @discardableResult
        func addWorkout(_ name: String, daysAgo: Int = 1, doing exercise: ExerciseDTO? = nil) -> UUID {
            var fields = WorkoutFields(name: name, doneOn: DayKey(date: .now.addingTimeInterval(-Double(daysAgo) * 86400)))
            if let exercise {
                fields.entries = [WorkoutEntry(exerciseID: exercise.id, name: exercise.fields.name, kind: exercise.kind, sets: [])]
            }
            let made = WorkoutDTO(id: UUID(), fields: fields, createdAt: .now)
            server.withState { $0.workouts.append(made) }
            return made.id
        }

        @discardableResult
        func addExercise(_ name: String) -> ExerciseDTO {
            let item = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: name))
            server.withState { $0.exercises.theirs[item.id] = item }
            return item
        }

        func isTraining(_ request: String) -> Bool {
            ["GET exercises", "GET workouts", "GET routines"].contains { request.hasPrefix($0) }
        }

        // MARK: Whole

        @Test func theFirstSyncBringsWorkoutsAndRoutinesButNotTheLibrary() async throws {
            addWorkout("A")
            let engine = try await makeEngine()
            let first = await requests { await engine.sync() }
            #expect(first.filter(isTraining) == ["GET workouts", "GET routines"])
            #expect(try workouts() == ["A"])
            #expect(try fetch(CachedRoutine.self).count == FakeTerminatorServer.sampleRoutines.count)
            #expect(try fetch(CachedExercise.self).isEmpty)
            // Nothing changed: neither the next sync nor the screens read any of it again.
            let second = try await requests {
                await engine.sync()
                _ = try await engine.readWorkoutsIfMissing()
                try await engine.readRoutinesIfMissing()
                try await engine.readWorkoutIfMissing(ofActivity: UUID())
            }
            #expect(second.filter(isTraining).isEmpty)
        }

        @Test func aScreenOpenedBeforeAnySyncReadsItself() async throws {
            for ago in 1...3 { addWorkout("\(ago)", daysAgo: ago) }
            let engine = try await makeEngine(pageSize: 2)
            #expect(try await engine.readWorkoutsIfMissing())
            #expect(try workouts() == ["1", "2"])
            try await engine.readRoutinesIfMissing()
            #expect(try !fetch(CachedRoutine.self).isEmpty)
        }

        /// Kept between launches: a screen no longer reads the latest again as it opens.
        @Test func howFarBackTheyWereReadIsKept() async throws {
            for ago in 1...5 { addWorkout("\(ago)", daysAgo: ago) }
            await (try await makeEngine(pageSize: 2)).sync()
            let engine = try await makeEngine(pageSize: 2)
            var hasOlder = false
            let sent = try await requests { hasOlder = try await engine.readWorkoutsIfMissing() }
            #expect(hasOlder && sent.isEmpty)
            while try await engine.loadOlderWorkouts() {}
            #expect(try workouts().count == 5)
            let again = try await makeEngine(pageSize: 2)
            #expect(try await again.readWorkoutsIfMissing() == false)
        }

        /// An older one is only known to be here once they've all been read.
        @Test func anActivitysIsAskedForWhileThereAreOlderOnes() async throws {
            for ago in 1...3 { addWorkout("\(ago)", daysAgo: ago) }
            let engine = try await makeEngine(pageSize: 2)
            await engine.sync()
            let sent = try await requests { try await engine.readWorkoutIfMissing(ofActivity: UUID()) }
            #expect(sent == ["GET workouts"])
        }

        /// With a cache started over, the old cursor would bring only changes into it, also when the
        /// first try at filling it fails partway.
        @Test func aNewCacheIsFilledEvenAfterAFailedTry() async throws {
            addWorkout("A")
            let engine = try await makeEngine()
            await engine.sync()
            try await engine.store.wipe()
            server.withState { $0.failingRoutes["GET workouts"] = 503 }
            #expect(await engine.sync().outcome != .succeeded)
            server.withState { $0.failingRoutes = [:] }
            #expect(await engine.sync().outcome == .succeeded)
            #expect(try workouts() == ["A"])
            #expect(try fetch(CachedActivity.self).count == 4)
        }

        @Test func aCursorFromBeforeTheyWereReadIsForgotten() throws {
            let suite = "training-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let url = try #require(URL(string: "http://localhost:8847")), user = UUID()
            defaults.set(["\(url.absoluteString) \(user.uuidString.lowercased())": "old"], forKey: "changesCursors.v6")
            #expect(ChangesCursors(defaults: defaults).cursor(server: url, user: user) == nil)
            #expect(defaults.object(forKey: "changesCursors.v6") == nil)
        }

        // MARK: Changes

        @Test func workoutsAddedChangedAndDeletedElsewhereCome() async throws {
            let (changed, gone) = (addWorkout("Changed"), addWorkout("Gone"))
            addWorkout("Same")
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { state in
                state.workouts.removeAll { $0.id == gone }
                for index in state.workouts.indices where state.workouts[index].id == changed {
                    state.workouts[index].fields.name = "Changed since"
                }
            }
            addWorkout("New", daysAgo: 400)
            let sent = await requests { await engine.sync() }
            #expect(try workouts() == ["Changed since", "New", "Same"])
            #expect(sent.filter(isTraining).isEmpty)
        }

        /// One from before what's been read may have others around it that haven't been.
        @Test func anOldOneThatComesDoesntCountAsReadingThatFar() async throws {
            for ago in 1...6 { addWorkout("\(ago)", daysAgo: ago) }
            let engine = try await makeEngine(pageSize: 2)
            await engine.sync()
            server.withState { state in
                for index in state.workouts.indices where state.workouts[index].fields.name == "5" {
                    state.workouts[index].fields.note = "x"
                }
            }
            await engine.sync()
            #expect(try workouts() == ["1", "2", "5"])
            #expect(try await engine.hasOlderWorkouts())
            while try await engine.loadOlderWorkouts() {}
            #expect(try workouts() == ["1", "2", "3", "4", "5", "6"])
        }

        @Test func exercisesAddedChangedUndoneAndDeletedElsewhereCome() async throws {
            addExercise("Gone")
            let squat = try sample("Barbell Squat"), plank = try sample("Plank")
            var changed = plank
            (changed.source, changed.fields.holdSeconds) = ("customized", 90)
            server.withState { [changed] in $0.exercises.theirs[plank.id] = changed }
            let engine = try await makeEngine()
            try await engine.refreshExercises()
            await engine.sync()
            #expect(try exercise("Plank")?.fields.holdSeconds == 90)

            var heavier = squat
            (heavier.source, heavier.fields.cues) = ("customized", ["Seat at 4"])
            server.withState { [heavier] in $0.exercises.theirs = [squat.id: heavier] }
            addExercise("Sled push")
            let sent = await requests { await engine.sync() }
            #expect(sent.filter(isTraining).isEmpty)
            #expect(try exercise("Gone") == nil)
            #expect(try exercise("Sled push")?.source == "own")
            #expect(try exercise("Barbell Squat")?.fields.cues == ["Seat at 4"])
            #expect(try exercise("Plank")?.source == "library")
            #expect(try exercise("Plank")?.fields == plank.fields)
            #expect(try fetch(CachedExercise.self).count == 9)
        }

        @Test func routinesComeWholeWhenOneChanges() async throws {
            let mine = RoutineDTO(id: UUID(), fields: RoutineFields(name: "Mine"))
            server.withState { $0.routines = [mine] }
            let engine = try await makeEngine()
            await engine.sync()
            #expect(try fetch(CachedRoutine.self).contains { $0.fields.name == "Mine" })
            server.withState { $0.routines = [RoutineDTO(id: UUID(), fields: RoutineFields(name: "Another"))] }
            let sent = await requests { await engine.sync() }
            #expect(sent.filter(isTraining).isEmpty)
            let names = try fetch(CachedRoutine.self).map(\.fields.name)
            #expect(names.contains("Another") && !names.contains("Mine"))
        }

        /// An exercise renamed elsewhere shows by its new name in the workouts that have it.
        @Test func aRenamedExerciseReachesItsWorkouts() async throws {
            let sled = addExercise("Sled")
            addWorkout("A", doing: sled)
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.exercises.theirs[sled.id]?.fields.name = "Sled push" }
            await engine.sync()
            #expect(try fetch(CachedWorkout.self).first?.fields.entries.first?.name == "Sled push")
            server.withState { $0.exercises.theirs = [:] }
            await engine.sync()
            #expect(try fetch(CachedWorkout.self).first?.fields.entries.first?.exerciseDeleted == true)
        }

        // MARK: Too many to send

        /// How far back is read again: as far as it was, never further.
        @Test(arguments: [0, 1, 200]) func manyRenamedAreReadAgainAsFarBackAsTheyWere(pagesRead: Int) async throws {
            let sled = addExercise("Sled")
            for ago in 1...102 { addWorkout("\(ago)", daysAgo: ago, doing: sled) }  // 101 without the one deleted
            let engine = try await makeEngine(pageSize: 20)
            await engine.sync()
            for _ in 0..<pagesRead where try await engine.hasOlderWorkouts() { try await engine.loadOlderWorkouts() }
            let cached = try workouts(), hadOlder = try await engine.hasOlderWorkouts()
            server.withState {
                $0.exercises.theirs[sled.id]?.fields.name = "Sled push"
                $0.workouts.removeAll { $0.fields.name == "3" }  // still in `deleted`
            }
            let sent = await requests { await engine.sync() }
            #expect(sent.count { $0 == "GET workouts" } == (pagesRead == 0 ? 1 : pagesRead == 1 ? 2 : 6))
            #expect(try Set(workouts()).isSuperset(of: Set(cached).subtracting(["3"])) && !workouts().contains("3"))
            #expect(try fetch(CachedWorkout.self).allSatisfy { $0.fields.entries.first?.name == "Sled push" })
            #expect(try await engine.hasOlderWorkouts() == hadOlder)
        }

        /// The cursor isn't kept, so the next sync is told again, and still goes as far back.
        @Test func readingThemAgainThatFailsPartwayGoesAsFarTheNextTime() async throws {
            let sled = addExercise("Sled")
            for ago in 1...101 { addWorkout("\(ago)", daysAgo: ago, doing: sled) }
            let engine = try await makeEngine(pageSize: 20)
            await engine.sync()
            while try await engine.loadOlderWorkouts() {}
            server.withState {
                $0.exercises.theirs[sled.id]?.fields.name = "Sled push"
                $0.afterWorkoutsPage = { $0.failingRoutes["GET workouts"] = 503 }
            }
            #expect(await engine.sync().outcome != .succeeded)
            server.withState {
                $0.afterWorkoutsPage = nil
                $0.failingRoutes = [:]
            }
            #expect(await engine.sync().outcome == .succeeded)
            #expect(try fetch(CachedWorkout.self).count == 101)
            #expect(try fetch(CachedWorkout.self).allSatisfy { $0.fields.entries.first?.name == "Sled push" })
        }

        /// A `reset` says nothing of what was deleted before it, nor does the cursor kept after it.
        @Test func deletedLongAgoTheyGoWithAFullPull() async throws {
            for ago in 1...10 { addWorkout("\(ago)", daysAgo: ago) }
            let engine = try await makeEngine(pageSize: 3)
            await engine.sync()
            while try await engine.loadOlderWorkouts() {}
            server.withState { $0.workouts.removeAll { ["6", "10"].contains($0.fields.name) } }
            #expect(await engine.sync(.everything).outcome == .succeeded)
            #expect(try workouts() == ["1", "2", "3", "4", "5", "7", "8", "9"])
        }

        /// Reading what's here again doesn't bring a page more each time.
        @Test func aFullPullReadsNoFurtherThanBefore() async throws {
            for ago in 1...10 { addWorkout("\(ago)", daysAgo: ago) }
            let engine = try await makeEngine(pageSize: 3)
            for _ in 0..<3 {
                let sent = await requests { await engine.sync(.everything) }
                #expect(sent.count { $0 == "GET workouts" } == 1)
                #expect(try workouts() == ["1", "2", "3"])
            }
        }

        /// Kept from before the rest (a sync brought it), or since the list was read again from the
        /// start: `/changes` had each of them, so reading again has to as well. Read between, there's
        /// no gap.
        @Test(arguments: [true, false]) func manyChangedReachTheOldOnesToo(fromAScreen: Bool) async throws {
            let sled = addExercise("Sled")
            for ago in 1...105 { addWorkout("\(ago)", daysAgo: ago, doing: sled) }
            let engine = try await makeEngine(pageSize: 20)
            await engine.sync()
            if fromAScreen {
                while try await engine.loadOlderWorkouts() {}
                try await engine.refreshWorkouts()
            } else {
                server.withState { state in
                    for index in state.workouts.indices where state.workouts[index].fields.name == "90" {
                        state.workouts[index].fields.note = "x"
                    }
                }
                await engine.sync()
                #expect(try workouts().count == 21)
            }
            server.withState { $0.exercises.theirs[sled.id]?.fields.name = "Sled push" }
            #expect(await engine.sync().outcome == .succeeded)
            #expect(try fetch(CachedWorkout.self).allSatisfy { $0.fields.entries.first?.name == "Sled push" })
            #expect(try workouts().contains("90") && workouts().contains("60"))
        }

        /// `read`: whether the library has been: one never needed isn't read for this either.
        @Test(arguments: [true, false]) func aNewLibraryIsReadAgainOnlyIfItEverWas(read: Bool) async throws {
            addWorkout("A", doing: try sample("Plank"))
            let engine = try await makeEngine()
            if read { try await engine.refreshExercises() }
            await engine.sync()
            server.withState { state in
                state.serverVersion = "0.99.0"
                for index in state.exercises.library.indices where state.exercises.library[index].fields.name == "Plank" {
                    state.exercises.library[index].fields.name = "Front plank"
                }
            }
            let sent = await requests { await engine.sync() }
            #expect(sent.contains("GET exercises") == read)
            #expect(try (exercise("Front plank") != nil) == read)
            #expect(try exercise("Plank") == nil)
            #expect(try fetch(CachedWorkout.self).first?.fields.entries.first?.name == "Front plank")
            #expect(try await engine.store.exerciseLibraryVersion() == (read ? "0.99.0" : nil))
        }

        // MARK: What's queued or only here

        /// Each kind with a change that can't be sent yet, changed or deleted elsewhere meanwhile.
        @Test(arguments: [true, false]) func aChangeStillQueuedStays(deletedElsewhere: Bool) async throws {
            let sled = addExercise("Sled"), workoutID = addWorkout("A")
            let mine = RoutineDTO(id: UUID(), fields: RoutineFields(name: "Mine"))
            server.withState { $0.routines = [mine] }
            let engine = try await makeEngine()
            try await engine.refreshExercises()
            await engine.sync()
            let exercise = try #require(try exercise("Sled")), workout = try #require(try fetch(CachedWorkout.self).first)
            let routine = try #require(try fetch(CachedRoutine.self).first { $0.fields.name == "Mine" })
            for route in ["PATCH exercises", "PATCH workouts", "PATCH routines"] { server.withState { $0.failingRoutes[route] = 503 } }
            var (exerciseEdit, workoutEdit, routineEdit) = (exercise.fields, workout.fields, routine.fields)
            (exerciseEdit.name, workoutEdit.name, routineEdit.name) = ("Sled here", "A here", "Mine here")
            try await engine.store.updateExercise(exercise.localID, from: exercise.fields, to: exerciseEdit)
            try await engine.store.updateWorkout(workout.localID, from: workout.fields, to: workoutEdit)
            try await engine.store.updateRoutine(routine.localID, from: routine.fields, to: routineEdit)
            server.withState { state in
                if deletedElsewhere {
                    (state.exercises.theirs, state.workouts, state.routines) = ([:], [], [])
                } else {
                    state.exercises.theirs[sled.id]?.fields.cues = ["There"]
                    for index in state.workouts.indices where state.workouts[index].id == workoutID {
                        state.workouts[index].fields.note = "There"
                    }
                    state.routines[0].fields.note = "There"
                }
            }
            await engine.sync()
            let shown = try #require(try self.exercise("Sled here"))
            #expect(shown.fields.cues == (deletedElsewhere ? [] : ["There"]))
            let row = try #require(try fetch(CachedWorkout.self).first)
            #expect(row.fields.name == "A here" && row.fields.note == (deletedElsewhere ? nil : "There"))
            let kept = try #require(try fetch(CachedRoutine.self).first { $0.fields.name == "Mine here" })
            #expect(kept.fields.note == (deletedElsewhere ? nil : "There"))
        }

        /// It isn't on the server, so nothing in a sync is about it.
        @Test func aWorkoutTheServerRefusedStaysThroughEverySync() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST workouts"] = 422 }
            try await engine.store.addWorkout(WorkoutFields(name: "Refused", doneOn: DayKey(date: .now.addingTimeInterval(-86400))))
            await engine.sync()  // refused, so this one is whole
            addWorkout("Another")
            await engine.sync()
            await engine.sync(.everything)
            #expect(try workouts() == ["Another", "Refused"])
            #expect(try fetch(CachedWorkout.self).first { $0.fields.name == "Refused" }?.refusal != nil)
        }

        /// Added here and stored, its answer lost: it comes as a change, and isn't doubled.
        @Test func oneWhoseAnswerWasLostIsntAddedTwice() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let fields = WorkoutFields(name: "Mine", doneOn: DayKey(date: .now.addingTimeInterval(-86400)))
            let id = try await engine.store.addWorkout(fields)
            _ = try await api.send(API.addWorkout(fields, clientID: id))
            server.withState { $0.failingRoutes["POST workouts"] = 503 }
            await engine.sync()
            #expect(try workouts() == ["Mine"])
            #expect(try fetch(CachedWorkout.self).first?.remoteID != nil)
        }

        // MARK: Reading the answer

        /// As in the server's docs/changes.md.
        @Test func theAnswerIsReadAsTheServerSendsIt() throws {
            let json = """
            {"cursor": "c", "reset": false, "exercises": [], "refetch_exercises": true, "workouts": [], "refetch_workouts": true,
             "routines": [], "deleted": {"exercises": ["00000000-0000-5000-8000-000000000001"],
             "workouts": ["00000000-0000-5000-8000-000000000002"]}}
            """
            let changes = try JSONCoding.makeDecoder().decode(ChangesDTO.self, from: Data(json.utf8))
            #expect(changes.refetchExercises && changes.refetchWorkouts && changes.routines?.isEmpty == true)
            #expect(changes.deleted.exercises.count == 1 && changes.deleted.workouts.count == 1)
            let quiet = try JSONCoding.makeDecoder().decode(ChangesDTO.self, from: Data(#"{"cursor": "c", "routines": null}"#.utf8))
            #expect(quiet.routines == nil && !quiet.refetchExercises && !quiet.refetchWorkouts)
        }

        @Test func oneInTwoPagesIsKeptOnceAsItCameLast() {
            struct Row: Identifiable, Equatable { var id: Int, name: String }
            let rows = [Row(id: 1, name: "a"), Row(id: 2, name: "b"), Row(id: 1, name: "c")]
            #expect(rows.keepingLast() == [Row(id: 2, name: "b"), Row(id: 1, name: "c")])
            #expect([Row]().keepingLast().isEmpty)
        }

        @Test(arguments: ["2026-12-01", "all"]) func howFarBackIsReadBackAsItWasKept(kept: String) {
            #expect(WorkoutsRead(kept: kept)?.kept == kept)
        }
        @Test(arguments: ["", "yesterday"]) func anythingElseIsNone(kept: String) { #expect(WorkoutsRead(kept: kept) == nil) }
    }
}
