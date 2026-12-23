import Foundation

/// The server's rules for workouts (its `models/workout.py` and `services/workouts.py`), checked
/// here before one is queued.
public enum WorkoutRules {
    public static let nameMax = 100
    public static let noteMax = 2000
    public static let entryNoteMax = 500
    public static let entriesMax = 100
    public static let setsMax = 100
    public static let repsRange = 1...10_000
    public static let weightMaxKg = 1000.0
    public static let secondsRange = 1...86_400

    public struct Problem: LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }

        public init(message: String) { self.message = message }

        static let gone = Problem(message: "That workout is gone.")
        static let activityTaken = Problem(message: "That activity has a workout already: change that one.")
    }

    /// Tidied as the server stores it, or why it would refuse it. Only `changed` is checked and
    /// tidied: the rest is the server's, and a newer one may allow what this version doesn't.
    public static func validated(
        _ fields: WorkoutFields, changed: Set<WorkoutField> = Set(WorkoutField.allCases), today: DayKey
    ) throws(Problem) -> WorkoutFields {
        var tidy = fields
        if changed.contains(.name) {
            let name = ActivityName.tidy(fields.name ?? "")
            tidy.name = name.isEmpty ? nil : name
            if length(tidy.name) > nameMax { throw Problem(message: "Its name can be at most \(nameMax) characters.") }
        }
        if changed.contains(.note) {
            tidy.note = ExerciseRules.text(fields.note)
            if length(tidy.note) > noteMax { throw Problem(message: "The note can be at most \(noteMax.formatted()) characters.") }
        }
        if changed.contains(.doneOn), fields.doneOn > today { throw Problem(message: "It can't be after today.") }
        if changed.contains(.entries) {
            if fields.entries.count > entriesMax { throw Problem(message: "A workout can have at most \(entriesMax) exercises.") }
            tidy.entries = []
            for entry in fields.entries { tidy.entries.append(try validated(entry)) }
        }
        return tidy
    }

    static func validated(_ entry: WorkoutEntry) throws(Problem) -> WorkoutEntry {
        var tidy = entry
        tidy.note = ExerciseRules.text(entry.note)
        if length(tidy.note) > entryNoteMax {
            throw Problem(message: "\(entry.name): its note can be at most \(entryNoteMax) characters.")
        }
        if entry.sets.count > setsMax { throw Problem(message: "\(entry.name): there can be at most \(setsMax) sets.") }
        for (index, set) in entry.sets.enumerated() {
            if let problem = problem(with: set) { throw Problem(message: "\(entry.name), set \(index + 1): \(problem)") }
        }
        return tidy
    }

    /// Why a set can't be saved; nil when it can.
    static func problem(with set: WorkoutSet) -> String? {
        if set.reps == nil, set.durationSeconds == nil { return "it needs its reps, or how long it was." }
        if let reps = set.reps, !repsRange.contains(reps) {
            return "reps are from \(repsRange.lowerBound) to \(repsRange.upperBound.formatted())."
        }
        if let seconds = set.durationSeconds, !secondsRange.contains(seconds) {
            return "the time is from \(secondsRange.lowerBound) to \(secondsRange.upperBound.formatted()) seconds."
        }
        if let weight = set.weightKg, !(0...weightMaxKg).contains(weight) {  // NaN and infinity too
            return "the weight can be at most \(weightText(weightMaxKg, .metric)), or \(weightText(weightMaxKg, .imperial))."
        }
        return nil
    }

    /// The day it is, or was, where the account is: what the server goes by. `timeZone`: the
    /// account's, or the server's when it has none; the phone's when that isn't known yet.
    public static func day(of date: Date = .now, timeZone: String?) -> DayKey {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return DayKey(date: date, calendar: calendar)
    }

    private static func length(_ text: String?) -> Int { InjuryRules.length(text) }

    // MARK: Weights and sets as they're shown

    static let kgPerPound = 0.45359237

    public static func weightUnit(_ units: UnitSystem) -> String { units == .imperial ? "lb" : "kg" }

    static func weight(_ kg: Double, _ units: UnitSystem) -> Double { units == .imperial ? kg / kgPerPound : kg }

    /// The number alone, to two decimals at most, as it's typed.
    public static func weightNumber(_ kg: Double, _ units: UnitSystem, locale: Locale = .current) -> String {
        weight(kg, units).formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }

    public static func weightText(_ kg: Double, _ units: UnitSystem, locale: Locale = .current) -> String {
        "\(weightNumber(kg, units, locale: locale)) \(weightUnit(units))"
    }

    /// "5 × 60 kg", "12 reps", "1:30", or what of it a set has.
    public static func text(_ set: WorkoutSet, _ units: UnitSystem, locale: Locale = .current) -> String {
        let weight = set.weightKg.map { weightText($0, units, locale: locale) }
        let time = set.durationSeconds.map(timeText)
        guard let reps = set.reps else { return [time, weight].compactMap(\.self).joined(separator: " · ") }
        let times = weight.map { "\(reps) × \($0)" } ?? (reps == 1 ? "1 rep" : "\(reps) reps")
        return [times, time].compactMap(\.self).joined(separator: " · ")
    }

    static func timeText(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        let pattern: Duration.TimeFormatStyle.Pattern = seconds < 3600 ? .minuteSecond : .hourMinuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }
}
