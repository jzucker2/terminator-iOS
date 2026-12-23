import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Attaching a workout to an activity, and which ones are offered.
extension StoreSuites.WorkoutSyncTests {
    private func activities() throws -> [UUID] {
        let ids = server.withState { $0.activities.map(\.id) }
        try #require(ids.count > 1)
        return ids
    }

    private func onServer(_ name: String) -> WorkoutFields? { onServer().first { $0.fields.name == name }?.fields }

    // MARK: Attaching

    @Test func oneOnItsOwnIsAttachedAndDetached() async throws {
        let run = try activities()[0]
        addOnTheWeb("A", daysAgo: 3)
        let engine = try await makeEngine()
        try await engine.refreshWorkouts()
        server.isOffline = true
        try await edit(engine, try row("A")) { $0.activityID = run }
        #expect(try row("A").activityID == run)  // at once
        server.isOffline = false
        await engine.sync()
        #expect(onServer("A")?.activityID == run && onServer("A")?.doneOn == day(3))  // its day stays
        try await edit(engine, try row("A")) { $0.activityID = nil }
        await engine.sync()
        #expect(onServer("A") != nil && onServer("A")?.activityID == nil)
        #expect(try issues().isEmpty)
    }

    @Test func oneWithAWorkoutIsRefusedHereAndNothingIsQueued() async throws {
        let run = try activities()[0]
        addOnTheWeb("A", activityID: run)
        addOnTheWeb("B")
        let engine = try await makeEngine()
        try await engine.refreshWorkouts()
        await #expect(throws: WorkoutRules.Problem.activityTaken) { try await edit(engine, try row("B")) { $0.activityID = run } }
        #expect(try queued() == 0 && row("B").activityID == nil)
        try await edit(engine, try row("A")) { $0.note = "Its own is no bother" }
        #expect(try queued() == 1)
    }

    @Test func oneTakenOnTheWebMeanwhileIsUndone() async throws {
        let run = try activities()[0]
        addOnTheWeb("B")
        let engine = try await makeEngine()
        try await engine.refreshWorkouts()
        addOnTheWeb("Theirs", activityID: run)
        try await edit(engine, try row("B")) { $0.activityID = run }
        await engine.sync()
        #expect(try row("B").activityID == nil && row("B").syncState == .synced)
        #expect(try issues().first?.contains("has a workout already") == true)
    }

    enum Later: CaseIterable { case nothing, rename, renameTwice, moveOn, delete }

    /// The one that had it is changed again after another took its place: still sent first.
    @Test(arguments: Later.allCases, [false, true])
    func anActivityHandedOverOfflineArrivesInOrder(later: Later, isNew: Bool) async throws {
        let (run, other) = (try activities()[0], try activities()[1])
        addOnTheWeb("A", activityID: run)
        if !isNew { addOnTheWeb("B") }
        let engine = try await makeEngine()
        try await engine.refreshWorkouts()
        server.isOffline = true
        try await edit(engine, try row("A")) { $0.note = "Before" }
        try await edit(engine, try row("A")) { $0.activityID = nil }
        if isNew {
            try await engine.store.addWorkout(WorkoutFields(name: "B", doneOn: today, activityID: run))
        } else {
            try await edit(engine, try row("B")) { $0.activityID = run }
        }
        switch later {
        case .nothing: break
        case .rename: try await edit(engine, try row("A")) { $0.name = "A2" }
        case .renameTwice:
            try await edit(engine, try row("A")) { $0.name = "A1" }
            try await edit(engine, try row("A1")) { $0.name = "A2" }
            #expect(try queued() == 4)  // both names as one, after the note, A's detaching and B
        case .moveOn: try await edit(engine, try row("A")) { $0.activityID = other }
        case .delete: try await engine.store.deleteWorkout(try row("A").localID)
        }
        server.isOffline = false
        await engine.sync()
        #expect(try issues().isEmpty && queued() == 0)
        #expect(onServer("B")?.activityID == run)
        let first = onServer("A") ?? onServer("A2")
        #expect((first == nil) == (later == .delete))
        if let first {
            #expect(first.activityID == (later == .moveOn ? other : nil) && first.note == "Before")
            #expect(first.name == ([.rename, .renameTwice].contains(later) ? "A2" : "A"))
        }
        #expect(try rows().allSatisfy { $0.syncState == .synced })
    }

    /// A push goes through what was queued as it began: the detach must still be there to be sent.
    @Test func oneDeletedDuringAPushStillFreesItsActivityFirst() async throws {
        let run = try activities()[0]
        addOnTheWeb("A", activityID: run)
        for name in ["B", "C"] { addOnTheWeb(name) }
        let engine = try await makeEngine()
        try await engine.refreshWorkouts()
        try await edit(engine, try row("C")) { $0.note = "First" }
        try await edit(engine, try row("A")) { $0.activityID = nil }
        try await edit(engine, try row("B")) { $0.activityID = run }
        server.gate.hold("PATCH workouts/")
        let push = Task { await engine.sync(pull: false) }
        await server.gate.arrival(of: "PATCH workouts/")
        try await engine.store.deleteWorkout(try row("A").localID)
        server.gate.release("PATCH workouts/")
        _ = await push.value
        await engine.sync()
        #expect(onServer("B")?.activityID == run && onServer("A") == nil)
        #expect(try issues().isEmpty && queued() == 0)
    }

    /// The server copies a deleted exercise only from a workout that has it.
    @Test func aRoutineSavedFromOneDetachedAndDeletedIsKept() async throws {
        let run = try activities()[0]
        let gone = WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", exerciseDeleted: true, sets: [WorkoutSet(reps: 5)])
        let id = addOnTheWeb("A", activityID: run)
        server.withState { state in
            state.routines = []
            for index in state.workouts.indices where state.workouts[index].id == id { state.workouts[index].fields.entries = [gone] }
        }
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        try await edit(engine, try row("A")) { $0.activityID = nil }
        let workout = try row("A")
        try await engine.store.addRoutine(RoutineFields(name: "Sleds", entries: workout.fields.entries), fromWorkout: workout.localID)
        try await engine.store.deleteWorkout(workout.localID)
        server.isOffline = false
        await engine.sync()
        #expect(server.withState { $0.routines.map(\.fields.name) } == ["Sleds"])
        #expect(try onServer("A") == nil && issues().isEmpty && queued() == 0)
    }

    /// Changed offline with an exercise that's then deleted, copied, and deleted: the copy has it all.
    /// `isNew`: the one copied was never sent. `isStuck`: nor can it be, for a while.
    @Test(arguments: [false, true], [(false, false), (true, false), (true, true)])
    func aCopyHasWhatWasChangedInOneDeletedSince(ofRoutine: Bool, isNewAndStuck: (Bool, Bool)) async throws {
        let (isNew, isStuck) = isNewAndStuck
        let run = try activities()[0]
        for name in ["A", "C"] { addOnTheWeb(name, activityID: name == "A" ? run : nil) }
        let engine = try await makeEngine()
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        let before = RoutineFields(name: "R")
        var source = try await engine.store.addRoutine(before)
        await engine.sync()
        try await engine.refreshExercises()
        server.isOffline = true
        let entries = [
            try entry("Barbell Squat", [WorkoutSet(reps: 3)]),
            WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        ]
        if ofRoutine {
            if isNew {
                source = try await engine.store.addRoutine(RoutineFields(name: "R2", entries: entries))
            } else {
                try await engine.store.updateRoutine(source, from: before, to: RoutineFields(name: "R2", entries: entries))
            }
            try await engine.store.deleteExercise(mine)
            try await engine.store.addWorkout(WorkoutFields(name: "Copy", doneOn: today, entries: entries), fromRoutine: source)
            try await engine.store.deleteRoutine(source)
        } else {
            try await edit(engine, try row("A")) {
                $0.activityID = nil
                if !isNew { $0.entries = entries }
            }
            source = try row("A").localID
            if isNew { source = try await engine.store.addWorkout(WorkoutFields(name: "New", doneOn: today, entries: entries)) }
            try await engine.store.deleteExercise(mine)
            try await edit(engine, try row("C")) { $0.activityID = run }
            try await engine.store.addRoutine(RoutineFields(name: "Copy", entries: entries), fromWorkout: source)
            try await engine.store.deleteWorkout(source)
        }
        server.isOffline = false
        if isStuck {
            server.withState { $0.failingRoutes = [ofRoutine ? "POST routines" : "POST workouts": 503] }
            for _ in 0..<7 { await engine.sync(.everything) }
            server.withState { $0.failingRoutes = [:] }
        }
        for _ in 0..<2 { await engine.sync(.everything) }
        let routines = server.withState { $0.routines.map(\.fields) }
        let copy = ofRoutine ? onServer("Copy")?.entries : routines.first { $0.name == "Copy" }?.entries
        #expect(copy?.map { $0.sets.first?.reps } == [3, 17])
        #expect(try issues().isEmpty && queued() == 0)
        #expect(routines.map(\.name) == (ofRoutine ? (isNew ? ["R"] : []) : ["R", "Copy"]))
        #expect(ofRoutine || (onServer("C")?.activityID == run && onServer("New") == nil && (onServer("A") == nil) == !isNew))
        #expect(!server.withState { $0.exercises.all.contains { $0.fields.name == "Mine" } })
    }

    /// Given up on though it was stored, detached here and its activity given to another, then deleted.
    @Test func oneGivenUpOnButStoredFreesItsActivityToo() async throws {
        let run = try activities()[0]
        addOnTheWeb("B")
        let engine = try await makeEngine()
        await engine.sync()
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today, activityID: run))
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await engine.sync(pull: false)
        server.withState { $0.lostAnswers = []; $0.failingRoutes = ["POST workouts": 503, "GET workouts": 503] }
        for _ in 0..<5 { await engine.sync(.everything) }
        #expect(try row("A").refusal != nil && onServer("A")?.activityID == run)
        server.isOffline = true
        try await edit(engine, try row("A")) { $0.activityID = nil }
        try await edit(engine, try row("B")) { $0.activityID = run }
        try await engine.store.deleteWorkout(try row("A").localID)
        server.withState { $0.failingRoutes = [:]; $0.isOffline = false }
        await engine.sync(pull: false)
        #expect(onServer("B")?.activityID == run && onServer("A") == nil)
        #expect(try queued() == 0)
    }

    /// Stored with its answer lost, then failing for good: what waits for its activity waits with it.
    @Test(arguments: [false, true]) func oneSetAsideHoldsUpOnlyWhatNeedsIt(isNew: Bool) async throws {
        let run = try activities()[0]
        for name in ["B", "C"] { addOnTheWeb(name) }
        let engine = try await makeEngine()
        await engine.sync()
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today, activityID: run))
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await engine.sync(pull: false)
        try await edit(engine, try row("A")) { $0.activityID = nil }
        if isNew {
            try await engine.store.addWorkout(WorkoutFields(name: "New", doneOn: today, activityID: run))
        } else {
            try await edit(engine, try row("B")) { $0.activityID = run }
            try await edit(engine, try row("B")) { $0.note = "After" }
        }
        try await edit(engine, try row("C")) { $0.note = "Meanwhile" }
        try await engine.store.deleteWorkout(try row("A").localID)
        server.withState { $0.lostAnswers = []; $0.failingRoutes = ["POST workouts": 503, "GET ": 503] }
        for _ in 0..<7 { await engine.sync(.everything) }
        #expect(onServer("C")?.note == "Meanwhile")
        #expect(try queued() == (isNew ? 4 : 5) && issues().isEmpty)
        server.withState { $0.failingRoutes = [:] }
        for _ in 0..<2 { await engine.sync(.everything) }
        #expect(onServer(isNew ? "New" : "B")?.activityID == run && onServer("A") == nil)
        #expect(isNew || onServer("B")?.note == "After")
        #expect(try issues().isEmpty && queued() == 0)
    }

    /// Its exercise, or the routine it's copied from, is deleted here while it waits.
    @Test(arguments: [false, true]) func whatOneWaitingNeedsIsDeletedAfterIt(fromRoutine: Bool) async throws {
        let run = try activities()[0]
        addOnTheWeb("B")
        let sled = WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", exerciseDeleted: true, sets: [WorkoutSet(reps: 17)])
        let routine = UUID()
        server.withState { $0.routines = [RoutineDTO(id: routine, fields: .init(name: "Sleds", entries: [sled]))] }
        let engine = try await makeEngine()
        let exercise = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        await engine.sync()
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today, activityID: run))
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await engine.sync(pull: false)
        try await edit(engine, try row("A")) { $0.activityID = nil }
        if fromRoutine {
            let logged = WorkoutFields(name: "New", doneOn: today, activityID: run, entries: [sled])
            try await engine.store.addWorkout(logged, fromRoutine: routine)
            try await engine.store.deleteRoutine(routine)
        } else {
            try await edit(engine, try row("B")) {
                $0.activityID = run
                $0.entries = [WorkoutEntry(exerciseID: exercise, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])]
            }
            try await engine.store.deleteExercise(exercise)
        }
        try await engine.store.deleteWorkout(try row("A").localID)
        server.withState { $0.lostAnswers = []; $0.failingRoutes = ["POST workouts": 503, "GET ": 503] }
        for _ in 0..<7 { await engine.sync(.everything) }
        server.withState { $0.failingRoutes = [:] }
        for _ in 0..<2 { await engine.sync(.everything) }
        let kept = try #require(onServer(fromRoutine ? "New" : "B"))
        #expect(kept.activityID == run && kept.entries.first?.sets.first?.reps == 17)
        #expect(try issues().isEmpty && queued() == 0 && onServer("A") == nil)
        #expect(server.withState { fromRoutine ? $0.routines.isEmpty : !$0.exercises.all.contains { $0.fields.name == "Mine" } })
    }

    enum Second: CaseIterable { case note, sets, attach, detach }

    /// Saved offline with an exercise, which is then deleted, and then changed again.
    @Test(arguments: Second.allCases) func anEarlierSaveIsSentBeforeWhatCameAfterIt(second: Second) async throws {
        let (run, other) = (try activities()[0], try activities()[1])
        addOnTheWeb("A", activityID: second == .detach ? other : nil)
        let engine = try await makeEngine()
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        await engine.sync()
        server.isOffline = true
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
        #expect(try queued() == 3)
        server.isOffline = false
        await engine.sync()
        #expect(try issues().isEmpty && queued() == 0)
        let sent = try #require(onServer("A"))
        #expect(sent.entries.first?.sets.map(\.reps) == (second == .sets ? [17, 18] : [17]))
        #expect(sent.activityID == (second == .attach ? run : nil) && sent.note == (second == .note ? "Later" : nil))
        #expect(try row("A").syncState == .synced && row("A").fields.entries.count == 1)
    }

    @Test func aRefusedAttachmentKeepsAnEarlierSave() async throws {
        let run = try activities()[0]
        addOnTheWeb("A")
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        let squat = try entry("Barbell Squat", [WorkoutSet(reps: 17)])
        try await edit(engine, try row("A")) { $0.entries = [squat] }
        try await edit(engine, try row("A")) { $0.activityID = run }
        addOnTheWeb("Theirs", activityID: run)
        server.isOffline = false
        await engine.sync()
        #expect(try row("A").fields.entries.first?.sets.first?.reps == 17 && row("A").activityID == nil)
        #expect(onServer("A")?.entries.first?.sets.first?.reps == 17)
        #expect(try issues().count == 1)
    }

    /// Attached before it was ever sent, to one taken on the web meanwhile: only that is undone.
    @Test(arguments: [false, true], [false, true])
    func aRefusedAttachmentOfOneFromARoutineLetsLaterEditsThrough(isExerciseDeleted: Bool, isEditedAgain: Bool) async throws {
        let (run, other) = (try activities()[0], try activities()[1])
        var set = try entry("Barbell Squat", [WorkoutSet(reps: 4)])
        if isExerciseDeleted { (set.exerciseID, set.name, set.exerciseDeleted) = (UUID(), "Sled", true) }
        let routine = UUID()
        server.withState { [set] in $0.routines = [RoutineDTO(id: routine, fields: .init(name: "R", entries: [set]))] }
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        set.sets = [WorkoutSet(reps: 17)]
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today, entries: [set]), fromRoutine: routine)
        try await edit(engine, try row("A")) { $0.activityID = run }
        if isEditedAgain {
            try await edit(engine, try row("A")) {
                $0.activityID = other
                $0.note = "Later"
            }
        }
        addOnTheWeb("Theirs", activityID: run)
        server.isOffline = false
        for _ in 0..<2 { await engine.sync() }
        let sent = try #require(onServer("A"))
        #expect(sent.activityID == (isEditedAgain ? other : nil) && sent.note == (isEditedAgain ? "Later" : nil))
        #expect(sent.entries.first?.sets.first?.reps == 17)
        let kept = try row("A")
        #expect(kept.refusal == nil && kept.syncState == .synced && kept.activityID == sent.activityID)
        #expect(kept.fields.entries.first?.sets.first?.reps == 17 && kept.fields.note == sent.note)
        #expect(try issues().count == 1 && queued() == 0)
    }

    @Test func aRoutinesEarlierSaveIsSentFirstToo() async throws {
        let engine = try await makeEngine()
        let mine = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
        let id = try await engine.store.addRoutine(RoutineFields(name: "R"))
        await engine.sync()
        server.isOffline = true
        let before = RoutineFields(name: "R")
        var saved = before
        saved.entries = [WorkoutEntry(exerciseID: mine, name: "Mine", kind: "exercise", sets: [WorkoutSet(reps: 17)])]
        try await engine.store.updateRoutine(id, from: before, to: saved)
        try await engine.store.deleteExercise(mine)
        var renamed = saved
        for name in ["S", "T"] {
            let old = renamed
            renamed.name = name
            try await engine.store.updateRoutine(id, from: old, to: renamed)
        }
        #expect(try queued() == 3)  // both names as one
        server.isOffline = false
        await engine.sync()
        #expect(try issues().isEmpty && queued() == 0)
        let sent = server.withState { $0.routines.first { $0.fields.name == "T" } }
        #expect(sent?.fields.entries.first?.sets.first?.reps == 17)
    }

    /// Its sets were the rest of a routine's copy, still to be sent when it was attached.
    @Test func aRefusedAttachmentKeepsWhatWasLoggedFromARoutine() async throws {
        let run = try activities()[0]
        var sled = WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", exerciseDeleted: true, sets: [WorkoutSet(reps: 4)])
        let routine = UUID()
        server.withState { [sled] in $0.routines = [RoutineDTO(id: routine, fields: .init(name: "Sleds", entries: [sled]))] }
        let engine = try await makeEngine()
        await engine.sync()
        sled.sets = [WorkoutSet(reps: 17)]
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today, entries: [sled]), fromRoutine: routine)
        server.withState { $0.failingRoutes = ["PATCH workouts/": 503] }
        await engine.sync(pull: false)
        #expect(onServer("A") != nil || onServer("Sleds") != nil)  // the copy is there, its sets aren't yet
        try await edit(engine, try row("A")) { $0.activityID = run }
        addOnTheWeb("Theirs", activityID: run)
        server.withState { $0.failingRoutes = [:] }
        await engine.sync(.everything)
        #expect(try row("A").fields.entries.first?.sets.first?.reps == 17)
        #expect(try issues().contains { $0.contains("has a workout already") })
        #expect(onServer("A")?.entries.first?.sets.first?.reps == 17 && onServer("A")?.activityID == nil)
    }

    // MARK: Which are offered

    private func offered(
        _ starts: [(String, String?)], on day: String = "2026-03-08", timeZone: String? = "America/Los_Angeles",
        keeping kept: [String] = [], taken: [String] = [], deleted: [String] = []
    ) throws -> [String?] {
        let context = ModelContext(container)
        var ids: [String: UUID] = ["gone": UUID()]
        let sample = try #require(server.withState { $0.activities.first })
        for (index, (name, start)) in starts.enumerated() {
            var dto = sample
            (dto.id, dto.stravaID) = (UUID(), Int64(index))
            dto.startDate = try start.map { try Date($0, strategy: .iso8601) }
            ids[name] = dto.id
            let row = CachedActivity(dto: dto)
            row.displayName = name
            if deleted.contains(name) { row.syncState = .pendingDelete }
            context.insert(row)
            if taken.contains(name) {
                let fields = WorkoutFields(doneOn: today, activityID: dto.id)
                context.insert(try CachedWorkout(localID: UUID(), fields: fields, createdAt: .now))
            }
        }
        try context.save()
        return try WorkoutActivityChoice.offered(
            on: try #require(DayKey(rawValue: day)), timeZone: timeZone, keeping: kept.compactMap { ids[$0] }, in: context
        ).map(\.name)
    }

    /// The day the clocks go forward there is 23 hours: from 08:00 to 07:00 UTC.
    @Test func thoseOfTheAccountsDayEarliestFirst() throws {
        let starts = [
            ("last", "2026-03-09T06:59:59Z"), ("next day", "2026-03-09T07:00:00Z"), ("first", "2026-03-08T08:00:00Z"),
            ("day before", "2026-03-08T07:59:59Z"), ("undated", nil)
        ]
        #expect(try offered(starts) == ["first", "last"])
    }

    /// In Santiago, 7 September 2025 starts at 01:00.
    @Test(arguments: [("2025-09-07", ["first", "last"]), ("2025-09-08", ["next day"])])
    func aDayWithoutAMidnightEndsAtTheNext(day: String, names: [String]) throws {
        let starts = [
            ("day before", "2025-09-07T03:59:59Z"), ("first", "2025-09-07T04:00:00Z"),
            ("last", "2025-09-08T02:59:59Z"), ("next day", "2025-09-08T03:00:00Z")
        ]
        #expect(try offered(starts, on: day, timeZone: "America/Santiago") == names)
    }

    @Test func notOnesWithAWorkoutOrBeingDeleted() throws {
        let noon = "2026-03-08T19:00:00Z"
        #expect(try offered([("free", noon), ("taken", noon), ("deleted", noon)], taken: ["taken"], deleted: ["deleted"]) == ["free"])
    }

    @Test func itsOwnStaysWhateverItsDay() throws {
        let starts = [("morning", "2026-03-08T15:00:00Z"), ("its own", "2026-03-08T19:00:00Z"), ("older", "2026-02-01T19:00:00Z")]
        let kept = ["older", "older", "its own", "gone"]
        #expect(try offered(starts, keeping: kept, taken: ["its own", "older"]) == ["older", nil, "morning", "its own"])
    }

    @Test func noneThatDay() throws { #expect(try offered([]).isEmpty) }
}
