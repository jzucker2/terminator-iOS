import Foundation

/// The server's rules for routines (its `models/routine.py` and `services/routines.py`), checked
/// here before one is queued. A set is a workout's.
public enum RoutineRules {
    public static let entriesMax = 50
    public static let setsMax = 20
    public static let maxPerUser = 100

    typealias Problem = WorkoutRules.Problem

    static let gone = Problem(message: "That routine is gone.")
    static let builtIn = Problem(message: "That one is built in: make your own copy to change it.")
    static let tooMany = Problem(message: "You already have \(maxPerUser) routines: delete one first.")

    /// Whether a workout can be copied whole into a routine, as one with a deleted exercise has to be.
    static func checkCanCopy(_ entries: [WorkoutEntry]) throws(WorkoutRules.Problem) {
        let why: String
        if entries.count > entriesMax {
            why = "the workout has more than \(entriesMax) exercises"
        } else if let long = entries.first(where: { $0.sets.count > setsMax }) {
            why = "\(long.name) has more than \(setsMax) sets in the workout"
        } else {
            return
        }
        throw Problem(
            message: "This has an exercise you've deleted, so it can only be copied whole, and \(why). "
                + "Take the deleted exercise out, or shorten the workout first."
        )
    }

    /// Tidied as the server stores it, or why it would refuse it. Only `changed` is checked.
    public static func validated(
        _ fields: RoutineFields, changed: Set<RoutineField> = Set(RoutineField.allCases)
    ) throws(WorkoutRules.Problem) -> RoutineFields {
        var tidy = fields
        if changed.contains(.name) {
            tidy.name = ActivityName.tidy(fields.name)
            if tidy.name.isEmpty { throw Problem(message: "Give it a name.") }
            if InjuryRules.length(tidy.name) > WorkoutRules.nameMax {
                throw Problem(message: "Its name can be at most \(WorkoutRules.nameMax) characters.")
            }
        }
        if changed.contains(.note) {
            tidy.note = ExerciseRules.text(fields.note)
            if InjuryRules.length(tidy.note) > WorkoutRules.noteMax {
                throw Problem(message: "The note can be at most \(WorkoutRules.noteMax.formatted()) characters.")
            }
        }
        if changed.contains(.entries) {
            if fields.entries.count > entriesMax { throw Problem(message: "A routine can have at most \(entriesMax) exercises.") }
            tidy.entries = []
            for entry in fields.entries {
                if entry.sets.count > setsMax {
                    throw Problem(message: "\(entry.name): a routine can have at most \(setsMax) sets of each exercise.")
                }
                tidy.entries.append(try WorkoutRules.validated(entry))
            }
        }
        return tidy
    }
}
