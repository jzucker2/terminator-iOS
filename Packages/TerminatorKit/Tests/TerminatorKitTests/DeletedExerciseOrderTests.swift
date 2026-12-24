import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Workouts and routines with an exercise that's deleted before they're sent.
extension StoreSuites.WorkoutSyncTests {
    enum Second: CaseIterable { case note, sets, attach, detach }

    /// How the phone comes to know the server's id of an exercise made here.
    enum Answer: CaseIterable { case received, lost, lostThenPulled }

    /// Makes an exercise, and goes offline; returns its local id.
    private func makeExercise(_ engine: SyncEngine, _ answer: Answer) async throws -> UUID {
        if answer != .received { server.withState { $0.lostAnswers = ["POST exercises"] } }
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        await engine.sync()
        server.withState { $0.lostAnswers = []; $0.isOffline = true }
        return mine
    }

    /// Back online, with the server's exercises read before anything is sent when they're to be.
    private func reconnect(_ engine: SyncEngine, _ answer: Answer) async throws {
        if answer == .lostThenPulled {
            let own = server.withState { $0.exercises.all.filter { $0.fields.name == "Mine" } }
            try #require(own.count == 1)
            _ = try await engine.store.applyOwnExercises(own)
        }
        server.isOffline = false
        for _ in 0..<2 { await engine.sync() }
    }

    /// The copy's sets aren't those of the workout it's copied from.
    @Test(arguments: Answer.allCases) func aCopyKeepsItsOwnSetsOfADeletedExercise(answer: Answer) async throws {
        addOnTheWeb("A")
        let engine = try await makeEngine()
        await engine.sync()
        try await engine.refreshExercises()
        let mine = try await makeExercise(engine, answer)
        var set = WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        try await edit(engine, try row("A")) { [set] in $0.entries = [set] }
        try await engine.store.deleteExercise(mine)
        set.sets = [WorkoutSet(reps: 23)]
        try await engine.store.addRoutine(RoutineFields(name: "Copy", entries: [set]), fromWorkout: try row("A").localID)
        try await reconnect(engine, answer)
        let copy = server.withState { $0.routines.first { $0.fields.name == "Copy" } }
        #expect(copy?.fields.entries.first?.sets.first?.reps == 23)
        #expect(onServer("A")?.entries.first?.sets.first?.reps == 17)
        #expect(try issues().isEmpty && queued() == 0)
    }

    /// Its form was open while the exercise's delete was sent, or its next save still waits.
    @Test(arguments: Answer.allCases, [false, true])
    func aFormOpenedBeforeAnExerciseWentStillSaves(answer: Answer, isWorkoutSent: Bool) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let mine = try await makeExercise(engine, answer)
        let set = WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        try await engine.store.addWorkout(WorkoutFields(name: "New", doneOn: today, entries: [set]))
        try await engine.store.deleteExercise(mine)
        let form = try row("New")
        let (id, before) = (form.localID, form.fields)
        if !isWorkoutSent { try await edit(engine, form) { $0.note = "Waiting" } }
        try await reconnect(engine, answer)
        var after = before
        after.entries[0].sets.append(WorkoutSet(reps: 18))
        try await engine.store.updateWorkout(id, from: before, to: after)
        await engine.sync()
        #expect(onServer("New")?.entries.first?.sets.map(\.reps) == [17, 18])
        #expect(try issues().isEmpty && queued() == 0)
    }

    /// Saved offline with an exercise, which is then deleted, and then changed again.
    @Test(arguments: Second.allCases, Answer.allCases)
    func anEarlierSaveIsSentBeforeWhatCameAfterIt(second: Second, answer: Answer) async throws {
        let (run, other) = (try activities()[0], try activities()[1])
        addOnTheWeb("A", activityID: second == .detach ? other : nil)
        let engine = try await makeEngine()
        await engine.sync()
        let mine = try await makeExercise(engine, answer)
        try await edit(engine, try row("A")) {
            $0.entries = [WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])]
        }
        try await engine.store.deleteExercise(mine)
        try await edit(engine, try row("A")) {
            switch second {
            case .note: $0.note = "Later"
            case .sets: $0.entries[0].sets.append(WorkoutSet(reps: 18))
            case .attach: $0.activityID = run
            case .detach: $0.activityID = nil
            }
        }
        #expect(try queued() == (answer == .received ? 3 : 4))
        try await reconnect(engine, answer)
        #expect(try issues().isEmpty && queued() == 0)
        let sent = try #require(onServer("A"))
        #expect(sent.entries.first?.sets.map(\.reps) == (second == .sets ? [17, 18] : [17]))
        #expect(sent.activityID == (second == .attach ? run : nil) && sent.note == (second == .note ? "Later" : nil))
        #expect(try row("A").syncState == .synced && row("A").fields.entries.count == 1)
    }

    private func again(_ name: String) throws -> (entries: [WorkoutEntry], leftOut: [String]) {
        try WorkoutLastTime.again(try row(name).fields, in: ModelContext(container))
    }

    /// Left out from when it's deleted here until the server says so, in one sent or not, and what's
    /// left can be saved. `isStored`: whether the server ever had the exercise.
    @Test(arguments: [false, true], [false, true])
    func aDeletedExerciseIsLeftOutThroughout(isStored: Bool, hasLibrary: Bool) async throws {
        let engine = try await makeEngine()
        if hasLibrary { try await engine.refreshExercises() }
        if !isStored { server.isOffline = true }
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        let entries = [
            try entry("Barbell Squat"), WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        ]
        try await engine.store.addWorkout(WorkoutFields(name: "Old", doneOn: today, entries: entries))
        await engine.sync()
        #expect(try again("Old").leftOut.isEmpty)
        server.isOffline = true
        try await engine.store.deleteExercise(mine)
        #expect(try again("Old").leftOut == ["Mine"])
        server.isOffline = false
        await engine.sync(pull: false)  // the delete's sent, and nothing's been read since
        #expect(try again("Old").leftOut == ["Mine"])
        let kept = try again("Old").entries
        try await engine.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: kept))
        await engine.sync()
        #expect(onServer("Again")?.entries.map(\.name) == ["Barbell Squat"])
    }

    /// Its form was opened before the exercise's delete was sent, and changes something else after. The delete
    /// is made here, or found out from the server.
    @Test(arguments: [false, true], [false, true])
    func anEditFromAnOlderFormKeepsTheDeletion(hasLibrary: Bool, isElsewhere: Bool) async throws {
        let engine = try await makeEngine()
        if hasLibrary { try await engine.refreshExercises() }
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        await engine.sync()
        let entries = [
            try entry("Barbell Squat"), WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        ]
        try await engine.store.addWorkout(WorkoutFields(name: "Old", doneOn: today, entries: entries))
        try await engine.store.addRoutine(RoutineFields(name: "Old", entries: entries))
        await engine.sync()
        let (workout, before) = (try row("Old").localID, try row("Old").fields)
        let routine = try #require(try routineRow("Old"))
        let (routineID, routineBefore) = (routine.localID, routine.fields)
        if isElsewhere {
            let remote = try #require(server.withState { $0.exercises.theirs.values.first { $0.fields.name == "Mine" }?.id })
            server.withState { $0.exercises.theirs[remote] = nil }
            try await engine.refreshExercises()
            try await engine.refreshWorkouts()
        } else {
            try await engine.store.deleteExercise(mine)
            await engine.sync(pull: false)
        }
        server.isOffline = true
        var after = before
        after.entries[0].sets.append(WorkoutSet(reps: 3))
        try await engine.store.updateWorkout(workout, from: before, to: after)
        #expect(try again("Old").leftOut == ["Mine"])
        var routineAfter = routineBefore
        routineAfter.entries[0].sets.append(WorkoutSet(reps: 3))
        try await engine.store.updateRoutine(routineID, from: routineBefore, to: routineAfter)
        #expect(try routineRow("Old")?.fields.entries.map(\.exerciseDeleted) == [false, true])
        // From a form that's as old: logged as the routine's, which may still have it.
        try await engine.store.addWorkout(
            WorkoutFields(name: "Logged", doneOn: today, entries: routineBefore.entries), fromRoutine: routineID
        )
        try await engine.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: try again("Old").entries))
        server.isOffline = false
        for _ in 0..<2 { await engine.sync() }
        #expect(try issues().isEmpty && queued() == 0)
        #expect(onServer("Old")?.entries.first?.sets.last?.reps == 3 && onServer("Again")?.entries.count == 1)
        #expect(onServer("Logged")?.entries.count == 2)
    }

    /// A new name shows the server's copy of the rest again.
    @Test(arguments: [false, true]) func renamingARoutineKeepsTheDeletion(hasLibrary: Bool) async throws {
        let engine = try await makeEngine()
        if hasLibrary { try await engine.refreshExercises() }
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        let set = WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        try await engine.store.addRoutine(RoutineFields(name: "Old", entries: [set]))
        await engine.sync()
        try await engine.store.deleteExercise(mine)
        await engine.sync(pull: false)
        server.isOffline = true
        let routine = try #require(try routineRow("Old"))
        let id = routine.localID
        var renamed = routine.fields
        renamed.name = "New"
        try await engine.store.updateRoutine(id, from: routine.fields, to: renamed)
        let shown = try #require(try routineRow("New")).fields
        #expect(shown.entries.map(\.exerciseDeleted) == [true])
        try await engine.store.addWorkout(WorkoutFields(name: "Logged", doneOn: today, entries: shown.entries), fromRoutine: id)
        server.isOffline = false
        for _ in 0..<2 { await engine.sync() }
        #expect(try issues().isEmpty && onServer("Logged")?.entries.count == 1)
    }

    private func routineRow(_ name: String) throws -> CachedRoutine? {
        try ModelContext(container).fetch(FetchDescriptor<CachedRoutine>()).first { $0.fields.name == name }
    }

    /// How it's deleted while a form is open: here, its delete waiting or sent; on the web, with its row here
    /// or known only from the workout the server sends again.
    enum Deletion: CaseIterable { case waiting, sent, elsewhere, onlyInWorkouts }

    /// A form filled in before the deletion can't save the exercise anywhere new, and says which. What
    /// had it already keeps it.
    @Test(arguments: Deletion.allCases) func anOpenFormSaysWhatWasDeleted(_ deletion: Deletion) async throws {
        let engine = try await makeEngine()
        let sled = ExerciseDTO(
            id: UUID(), kind: "exercise", source: ExerciseWords.own, fields: ExerciseFields(name: "Sled"), attribution: nil
        )
        if deletion != .onlyInWorkouts { server.withState { $0.exercises.theirs[sled.id] = sled } }
        try await engine.refreshExercises()
        server.withState { $0.exercises.theirs[sled.id] = sled }
        let squat = try entry("Barbell Squat")
        let sleds = WorkoutEntry(exerciseID: sled.id, name: "Sled", kind: "exercise", sets: [WorkoutSet(reps: 9)])
        let both = [squat, sleds]
        try await engine.store.addWorkout(WorkoutFields(name: "Old", doneOn: today, entries: both))
        try await engine.store.addWorkout(WorkoutFields(name: "Other", doneOn: today, entries: [squat]))
        try await engine.store.addRoutine(RoutineFields(name: "Old", entries: both))
        try await engine.store.addRoutine(RoutineFields(name: "Other", entries: [squat]))
        await engine.sync()
        let form = try again("Old").entries
        #expect(form.count == 2)

        switch deletion {
        case .waiting, .sent:
            let row = try #require(try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()).first { $0.remoteID == sled.id })
            server.isOffline = deletion == .waiting
            try await engine.store.deleteExercise(row.localID)
            await engine.sync(pull: false)
        case .elsewhere, .onlyInWorkouts:
            server.withState { $0.exercises.theirs[sled.id] = nil }
            if deletion == .elsewhere { try await engine.refreshExercises() }
            try await engine.refreshWorkouts()
        }
        let waiting = try queued()
        let problem = WorkoutRules.Problem(message: "Sled has been deleted since. Remove it here, then save.")
        let (other, otherRoutine) = (try row("Other"), try #require(try routineRow("Other")))
        var (workout, routine) = (other.fields, otherRoutine.fields)
        workout.entries = form
        routine.entries = form
        await #expect(throws: problem) {
            try await engine.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: form))
        }
        await #expect(throws: problem) { try await engine.store.addRoutine(RoutineFields(name: "Again", entries: form)) }
        await #expect(throws: problem) {
            try await engine.store.updateWorkout(other.localID, from: other.fields, to: workout)
        }
        await #expect(throws: problem) {
            try await engine.store.updateRoutine(otherRoutine.localID, from: otherRoutine.fields, to: routine)
        }
        #expect(try queued() == waiting)
        #expect(try ModelContext(container).fetch(CachedWorkout.latestFirst).allSatisfy { $0.fields.name != "Again" })

        // Removed from the form, it saves; so do copies of what had it, and that itself.
        try await engine.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: form.filter { $0.name != "Sled" }))
        let routineID = try #require(try routineRow("Old")).localID
        try await engine.store.addWorkout(WorkoutFields(name: "Planned", doneOn: today, entries: both), fromRoutine: routineID)
        let old = try row("Old")
        try await engine.store.addRoutine(RoutineFields(name: "Copy", entries: both), fromWorkout: old.localID)
        var more = old.fields
        more.entries[1].sets.append(WorkoutSet(reps: 4))
        try await engine.store.updateWorkout(old.localID, from: old.fields, to: more)
        server.isOffline = false
        for _ in 0..<2 { await engine.sync() }
        #expect(try issues().isEmpty && queued() == 0)
        #expect(onServer("Again")?.entries.count == 1 && onServer("Planned")?.entries.count == 2)
        #expect(onServer("Old")?.entries.last?.sets.count == 2)
        #expect(server.withState { $0.routines.first { $0.fields.name == "Copy" }?.fields.entries.count } == 2)
    }

    /// Made on this phone, so a form opened before the workout was sent has the exercise's local id, and the
    /// server's workouts tell of its deletion by the other. `isChanged`: with a change of its own still queued.
    @Test(arguments: [false, true], [false, true])
    func aFormWithTheLocalIDSaysWhatTheServersWorkoutsTell(hasLibrary: Bool, isChanged: Bool) async throws {
        let engine = try await makeEngine()
        if hasLibrary { try await engine.refreshExercises() }
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        await engine.sync()
        let set = WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        try await engine.store.addWorkout(WorkoutFields(name: "Old", doneOn: today, entries: [try entry("Barbell Squat"), set]))
        let form = try again("Old").entries
        #expect(form.last?.exerciseID == mine)
        await engine.sync()
        func exercise() throws -> CachedExercise? {
            try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()).first { $0.localID == mine }
        }
        let remote = try #require(try exercise()?.remoteID)
        try #require(remote != mine)
        if isChanged {
            let before = try #require(try exercise()).fields
            var after = before
            after.name = "Mine too"
            try await engine.store.updateExercise(mine, from: before, to: after)
        }
        let waiting = try queued()
        server.withState { $0.exercises.theirs[remote] = nil }
        if isChanged {  // refreshing would send the change first
            var told = try #require(try row("Old").server)
            told.fields.entries[1].exerciseDeleted = true
            try await engine.store.applyWorkout(told.id, told)
        } else {
            try await engine.refreshWorkouts()
        }
        #expect(try (exercise() == nil) == !isChanged)  // the picker doesn't offer it any more
        let problem = WorkoutRules.Problem(message: "Mine has been deleted since. Remove it here, then save.")
        await #expect(throws: problem) {
            try await engine.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: form))
        }
        await #expect(throws: problem) { try await engine.store.addRoutine(RoutineFields(name: "Again", entries: form)) }
        #expect(try queued() == waiting)
        // What had it keeps it, by either id.
        let old = try row("Old")
        var more = old.fields
        more.entries = form
        more.entries[1].sets.append(WorkoutSet(reps: 4))
        try await engine.store.updateWorkout(old.localID, from: old.fields, to: more)
        try await engine.store.addRoutine(RoutineFields(name: "Copy", entries: form), fromWorkout: old.localID)
        for _ in 0..<2 { await engine.sync() }
        #expect(onServer("Old")?.entries.last?.sets.count == 2)
        #expect(server.withState { $0.routines.first { $0.fields.name == "Copy" }?.fields.entries.count } == 2)
        #expect(try queued() == 0 && issues().count == (isChanged ? 1 : 0))  // only the exercise's own change
    }

    /// The exercise was never read here, and only a routine or a newer workout tells it's been deleted. Opened
    /// again, the app still knows of the older workout. `isEdited`: with a change of it still queued.
    @Test(arguments: [false, true], [false, true])
    func whatOneTellsIsKeptWithTheOthers(isToldByRoutine: Bool, isEdited: Bool) async throws {
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        let sled = WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", sets: [WorkoutSet(reps: 9)])
        let squat = try entry("Barbell Squat")
        let ids = [addOnTheWeb("Old"), addOnTheWeb("Newer")]
        let routine = RoutineDTO(id: UUID(), fields: RoutineFields(name: "Sleds", entries: [squat, sled]))
        server.withState { state in
            state.exercises.theirs[sled.exerciseID] = ExerciseDTO(
                id: sled.exerciseID, kind: "exercise", source: ExerciseWords.own, fields: ExerciseFields(name: "Sled"), attribution: nil
            )
            for index in state.workouts.indices where ids.contains(state.workouts[index].id) {
                state.workouts[index].fields.entries = [squat, sled]
            }
            state.routines = [routine]
        }
        try await engine.refreshWorkouts()
        try await engine.refreshRoutines()
        let old = try row("Old")
        #expect(try again("Old").leftOut.isEmpty)
        server.isOffline = true
        if isEdited {
            var more = old.fields
            more.entries[0].sets.append(WorkoutSet(reps: 4))
            try await engine.store.updateWorkout(old.localID, from: old.fields, to: more)
        }
        server.withState { $0.exercises.theirs[sled.exerciseID] = nil }
        var told = sled
        told.exerciseDeleted = true
        if isToldByRoutine {
            var dto = routine
            dto.fields.entries = [squat, told]
            try await engine.store.applyRoutines([dto])
        } else {
            var dto = try #require(try row("Newer").server)
            dto.fields.entries = [squat, told]
            try await engine.store.applyWorkout(dto.id, dto)
        }

        let reopened = try await makeEngine(isLoggedIn: true)
        #expect(await reopened.store.deletedExercises.isEmpty)
        let (entries, leftOut) = try again("Old")
        #expect(entries.map(\.name) == ["Barbell Squat"] && leftOut == ["Sled"])
        #expect(try routineRow("Sleds")?.fields.entries.map(\.exerciseDeleted) == [false, true])
        try await reopened.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: entries))
        // A change of its name shows the server's copy of the rest again.
        let (shown, id) = (try row("Old").fields, old.localID)
        var renamed = shown
        renamed.name = "Older"
        try await reopened.store.updateWorkout(id, from: shown, to: renamed)
        #expect(try again("Older").leftOut == ["Sled"])
        server.isOffline = false
        for _ in 0..<2 { await reopened.sync() }
        #expect(try issues().isEmpty && queued() == 0 && onServer("Again")?.entries.count == 1)
        #expect(onServer("Older")?.entries.first?.sets.count == squat.sets.count + (isEdited ? 1 : 0))
    }

    /// Several at once, some made here and known by two ids, one never here: each is marked in all that name it.
    @Test func severalDeletionsLearnedAtOnce() async throws {
        let engine = try await makeEngine()
        var made: [WorkoutEntry] = []
        for name in ["One", "Two", "Three"] {
            let id = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: name))
            made.append(WorkoutEntry(exerciseID: id, name: name, kind: "exercise", sets: [WorkoutSet(reps: 1)]))
        }
        await engine.sync()
        let never = WorkoutEntry(exerciseID: UUID(), name: "Never", kind: "exercise", sets: [WorkoutSet(reps: 1)])
        server.isOffline = true
        let squat = try entry("Barbell Squat")
        // Not sent yet, so by the local ids, but for the last.
        let id = try await engine.store.addWorkout(WorkoutFields(name: "Old", doneOn: today, entries: [squat] + made + [never]))
        let rows = try ModelContext(container).fetch(FetchDescriptor<CachedExercise>())
        let told = try made.dropLast().map { entry in
            var told = entry
            told.exerciseID = try #require(rows.first { $0.localID == entry.exerciseID }?.remoteID)
            told.exerciseDeleted = true
            return told
        }
        var neverTold = never
        neverTold.exerciseDeleted = true
        try await engine.store.applyRoutines([RoutineDTO(id: UUID(), fields: RoutineFields(name: "Told", entries: told + [neverTold]))])

        let marked = try row("Old").fields.entries
        #expect(marked.map(\.exerciseDeleted) == [false, true, true, false, true])
        #expect(marked[1...2].map(\.exerciseID) == told.map(\.exerciseID))
        #expect(try again("Old").leftOut == ["One", "Two", "Never"])
        let left = try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()).filter { $0.source == ExerciseWords.own }
        #expect(left.map(\.fields.name) == ["Three"])
        guard case let .addWorkout(_, sent, _) = try ModelContext(container).fetch(FetchDescriptor<PendingOperation>())
            .compactMap(\.operation).first(where: { $0.entityKey.starts(with: OutboxOperation.workoutKey(id)) })
        else { Issue.record("its add isn't queued"); return }
        #expect(sent.entries.map(\.exerciseDeleted) == [false, true, true, false, true])
    }

    /// Kept with why, it can't be sent again as it is, only without what's deleted.
    @Test func aRefusedWorkoutIsPutRightWithoutTheDeletedExercise() async throws {
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        let sent = WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", sets: [WorkoutSet(reps: 9)])
        try await engine.store.addWorkout(WorkoutFields(name: "Kept", doneOn: today, entries: [try entry("Barbell Squat"), sent]))
        await engine.sync()
        let kept = try row("Kept")
        #expect(kept.refusal != nil)
        // Another workout, logged on the web while there was one, tells that it's been deleted.
        let web = addOnTheWeb("Web")
        server.withState { state in
            for index in state.workouts.indices where state.workouts[index].id == web { state.workouts[index].fields.entries = [sent] }
        }
        try await engine.refreshWorkouts()
        var noted = kept.fields
        noted.note = "Windy"
        await #expect(throws: WorkoutRules.Problem.self) {
            try await engine.store.updateWorkout(kept.localID, from: kept.fields, to: noted)
        }
        #expect(try row("Kept").refusal != nil && queued() == 0)
        noted.entries.removeLast()
        try await engine.store.updateWorkout(kept.localID, from: kept.fields, to: noted)
        await engine.sync()
        #expect(try onServer("Kept")?.entries.count == 1 && row("Kept").refusal == nil)
    }

    /// Undoing a change to a library exercise is sent as a delete, but the exercise is still there.
    @Test func aLibraryExerciseWithItsChangesUndoneIsStillDoneAgain() async throws {
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        let squat = try #require(try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()).first {
            $0.fields.name == "Barbell Squat"
        })
        var changed = squat.fields
        changed.name = "My squat"
        try await engine.store.updateExercise(squat.localID, from: squat.fields, to: changed)
        try await engine.store.addWorkout(WorkoutFields(name: "Old", doneOn: today, entries: [try entry("Barbell Squat")]))
        await engine.sync()
        server.isOffline = true
        try await engine.store.deleteExercise(squat.localID)
        #expect(try again("Old").entries.count == 1)
        server.isOffline = false
        await engine.sync()
        #expect(try again("Old").entries.count == 1 && again("Old").leftOut.isEmpty)
    }

    /// Added on the web since the exercises were read here, with a workout of it.
    @Test func aNewerExerciseThanThoseHereCanBeDoneAgain() async throws {
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        let new = ExerciseDTO(
            id: UUID(), kind: "exercise", source: ExerciseWords.own, fields: ExerciseFields(name: "New"), attribution: nil
        )
        server.withState { $0.exercises.theirs[new.id] = new }
        let id = addOnTheWeb("A")
        server.withState { state in
            for index in state.workouts.indices where state.workouts[index].id == id {
                state.workouts[index].fields.entries = [
                    WorkoutEntry(exerciseID: new.id, name: "New", kind: "exercise", sets: [WorkoutSet(reps: 3)])
                ]
            }
        }
        try await engine.refreshWorkouts()
        #expect(try WorkoutLastTime.startable(in: ModelContext(container)).contains { $0.fields.name == "A" })
        try await engine.store.addWorkout(WorkoutFields(name: "Again", doneOn: today, entries: try again("A").entries))
        await engine.sync()
        #expect(try onServer("Again")?.entries.first?.sets == [WorkoutSet(reps: 3)] && issues().isEmpty)
    }
}
