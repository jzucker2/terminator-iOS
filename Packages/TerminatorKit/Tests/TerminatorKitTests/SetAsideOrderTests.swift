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

    @Test func anotherKindHoldsUpOnlyItsOwn() {
        let waiting = waits(for: .addInjury(localID: failing, fields: InjuryFields(name: "Knee", startedOn: day)), [
            .deleteInjury(localID: failing), edit(other, to: activity), .deleteInjury(localID: other)
        ])
        #expect(waiting == [true, false, false])
    }
}
