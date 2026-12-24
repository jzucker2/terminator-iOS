import Foundation
import Testing
@testable import TerminatorKit

/// What waits for an add that keeps failing, once its delete is queued.
@Suite("What waits for one set aside")
struct SetAsideOrderTests {
    let failing = UUID()
    let other = UUID()
    let routine = UUID()
    let activity = UUID()
    let day = DayKey(date: .now)

    func workout(_ activity: UUID? = nil) -> WorkoutFields { WorkoutFields(doneOn: day, activityID: activity) }
    func edit(_ id: UUID, to activity: UUID?, _ changed: Set<WorkoutField> = [.activityID]) -> OutboxOperation {
        .updateWorkout(localID: id, change: WorkoutChange(workout(activity), changed: changed))
    }
    /// Whether each waits, asked in the order they're queued in.
    func waits(for add: OutboxOperation, _ later: [OutboxOperation]) -> [Bool] {
        var aside = SetAside()
        aside.add(add, until: .now)
        return later.map { aside.holds($0) }
    }

    @Test func aWorkoutHoldsUpItsOwnAndWhatsCopiedFromIt() {
        let waiting = waits(for: .addWorkout(localID: failing, fields: workout(activity)), [
            edit(failing, to: nil), .deleteWorkout(localID: failing),
            .addRoutine(localID: routine, fields: .init(name: "R"), workoutID: failing),
            .updateRoutine(localID: routine, change: .init(from: .init(name: "R"), to: .init(name: "S"))),
            .setRotation(rules: RotationRules(days: [])),
            .addWorkout(localID: UUID(), fields: workout(), routineID: routine), .deleteRoutine(localID: routine)
        ])
        #expect(waiting == Array(repeating: true, count: 7))
    }

    @Test func anotherWorkoutWaitsFromWhenItsGivenAnActivity() {
        let waiting = waits(for: .addWorkout(localID: failing, fields: workout(activity)), [
            edit(other, to: nil), edit(other, to: activity, [.note]),
            edit(other, to: activity), edit(other, to: activity, [.note]), .deleteWorkout(localID: other),
            .addWorkout(localID: UUID(), fields: workout(activity))
        ])
        #expect(waiting == [false, false, true, true, true, true])
    }

    @Test func aWorkoutLetsTheRestThrough() {
        let waiting = waits(for: .addWorkout(localID: failing, fields: workout(activity)), [
            .addWorkout(localID: other, fields: workout()), .deleteWorkout(localID: other), .deleteDay(day: day),
            .addRoutine(localID: routine, fields: .init(name: "R")), .deleteRoutine(localID: routine),
            .setRotation(rules: RotationRules(days: [])), .deleteInjury(localID: other)
        ])
        #expect(waiting == Array(repeating: false, count: 7))
    }

    /// What's waiting needs its exercises, and what it's copied from, to be there still.
    @Test func whatSomethingWaitingNeedsStays() {
        let (exercise, source) = (UUID(), UUID())
        var logged = workout(activity)
        logged.entries = [WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", sets: [])]
        let after: [OutboxOperation] = [
            .deleteExercise(localID: exercise, undoes: false), .deleteExercise(localID: UUID(), undoes: true),
            .updateRoutine(localID: source, change: .init(from: .init(name: "R"), to: .init(name: "S"))), .deleteRoutine(localID: source)
        ]
        let stuck = OutboxOperation.addWorkout(localID: failing, fields: logged)
        let copied = OutboxOperation.addWorkout(localID: other, fields: logged, routineID: source)
        #expect(waits(for: stuck, [copied] + after) == [true, true, false, true, true])
        // The stuck one is being deleted, but a copy of it may be queued later, and need its exercises.
        #expect(waits(for: stuck, after) == [true, false, false, false])
        #expect(waits(for: copied, after) == [true, false, true, true])
        // Attached only: its exercises aren't sent.
        let bare = OutboxOperation.addWorkout(localID: failing, fields: workout(activity))
        #expect(waits(for: bare, [edit(other, to: activity)] + after) == [true, false, false, false, false])
    }

    @Test func oneThatUsesAStuckExerciseWaitsBetweenItsAddAndItsDelete() {
        var logged = workout()
        logged.entries = [WorkoutEntry(exerciseID: failing, name: "Mine", kind: "exercise", sets: [])]
        let waiting = waits(for: .addExercise(localID: failing, kind: "exercise", fields: ExerciseFields(name: "Mine")), [
            .addWorkout(localID: other, fields: logged), .addWorkout(localID: UUID(), fields: workout()),
            .addRoutine(localID: routine, fields: .init(name: "R", entries: logged.entries)),
            .deleteExercise(localID: failing, undoes: false)
        ])
        #expect(waiting == [true, false, true, true])
    }

    @Test func aRoutineTheWaitingRotationMayNameStays() {
        let waiting = waits(for: .addRoutine(localID: failing, fields: .init(name: "R")), [
            .deleteRoutine(localID: routine), .setRotation(rules: RotationRules(days: [])), .deleteRoutine(localID: routine)
        ])
        #expect(waiting == [false, true, true])
    }

    @Test func anotherKindHoldsUpOnlyItsOwn() {
        let waiting = waits(for: .addInjury(localID: failing, fields: InjuryFields(name: "Knee", startedOn: day)), [
            .deleteInjury(localID: failing), edit(other, to: activity), .deleteInjury(localID: other)
        ])
        #expect(waiting == [true, false, false])
    }
}
