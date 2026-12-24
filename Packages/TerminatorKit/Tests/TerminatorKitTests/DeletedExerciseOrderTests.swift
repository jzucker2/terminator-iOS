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
}
