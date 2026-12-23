import Foundation

/// A set as it's typed in the form.
public struct WorkoutSetDraft: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var reps = ""
    public var weight = ""
    public var seconds = ""
    /// The weight it opened with and how it showed: left as it was, it's sent back exactly, not
    /// as the rounded number shown.
    private var opened: (weightKg: Double, text: String)?

    public init() { id = UUID() }

    public init(_ set: WorkoutSet, units: UnitSystem, locale: Locale = .current) {
        id = UUID()
        reps = set.reps.map(String.init) ?? ""
        seconds = set.durationSeconds.map(String.init) ?? ""
        if let weightKg = set.weightKg {
            weight = WorkoutRules.weightNumber(weightKg, units, locale: locale)
            opened = (weightKg, weight)
        }
    }

    /// Another like it, as "Add set" starts with.
    public func copy() -> WorkoutSetDraft {
        var copy = WorkoutSetDraft()
        (copy.reps, copy.weight, copy.seconds, copy.opened) = (reps, weight, seconds, opened)
        return copy
    }

    public static func == (one: WorkoutSetDraft, other: WorkoutSetDraft) -> Bool {
        (one.id, one.reps, one.weight, one.seconds) == (other.id, other.reps, other.weight, other.seconds)
    }

    /// The set typed; nil when nothing was.
    public func set(units: UnitSystem, locale: Locale = .current) throws(WorkoutRules.Problem) -> WorkoutSet? {
        let typed = [reps, weight, seconds].map { $0.trimmingCharacters(in: .whitespaces) }
        if typed.allSatisfy(\.isEmpty) { return nil }
        var set = WorkoutSet()
        set.reps = try Self.whole(typed[0], "reps")
        set.durationSeconds = try Self.whole(typed[2], "the time")
        if let opened, opened.text == weight {
            set.weightKg = opened.weightKg
        } else if !typed[1].isEmpty {
            guard let value = NewMeasurement.number(from: typed[1], locale: locale) else {
                throw WorkoutRules.Problem(message: "“\(typed[1])” isn't a weight.")
            }
            set.weightKg = units == .imperial ? value * WorkoutRules.kgPerPound : value
        }
        return set
    }

    private static func whole(_ typed: String, _ what: String) throws(WorkoutRules.Problem) -> Int? {
        if typed.isEmpty { return nil }
        let digits = typed.compactMap(\.wholeNumberValue)
        guard digits.count == typed.count, digits.allSatisfy({ (0...9).contains($0) }), digits.count <= 9 else {
            throw WorkoutRules.Problem(message: "“\(typed)” isn't a whole number for \(what).")
        }
        return digits.reduce(0) { $0 * 10 + $1 }
    }
}

/// An exercise with its sets as they're typed in the form.
public struct WorkoutEntryDraft: Identifiable, Equatable, Sendable {
    public private(set) var entry: WorkoutEntry
    public var sets: [WorkoutSetDraft]
    public var note: String

    public var id: UUID { entry.id }

    public init(_ entry: WorkoutEntry, units: UnitSystem, locale: Locale = .current) {
        self.entry = entry
        sets = entry.sets.map { WorkoutSetDraft($0, units: units, locale: locale) }
        note = entry.note ?? ""
    }

    /// One just picked, with a set to fill in.
    public init(exercise: CachedExercise) {
        entry = WorkoutEntry(exerciseID: exercise.localID, name: exercise.name, kind: exercise.kind, attribution: exercise.attribution)
        sets = [WorkoutSetDraft()]
        note = ""
    }

    /// As typed, without the sets left blank.
    public func typed(units: UnitSystem, locale: Locale = .current) throws(WorkoutRules.Problem) -> WorkoutEntry {
        var typed = entry
        typed.note = note.isEmpty ? nil : note
        typed.sets = []
        for (index, set) in sets.enumerated() {
            do {
                if let set = try set.set(units: units, locale: locale) { typed.sets.append(set) }
            } catch {
                throw WorkoutRules.Problem(message: "\(entry.name), set \(index + 1): \(error.message)")
            }
        }
        return typed
    }
}
