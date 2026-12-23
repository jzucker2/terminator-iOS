import Foundation

/// What a workout totals chart measures.
public enum WorkoutMeasure: String, CaseIterable, Identifiable, Sendable {
    case volume = "Volume", sets = "Sets", reps = "Reps", time = "Time", workouts = "Workouts"

    public var id: Self { self }

    /// The bar's height, in the units shown.
    public func amount(_ sums: WorkoutTotalsDTO.Sums, _ units: UnitSystem) -> Double {
        switch self {
        case .volume: WorkoutRules.weight(sums.volumeKg, units)
        case .sets: Double(sums.sets)
        case .reps: Double(sums.reps)
        case .time: Double(sums.durationSeconds) / 60
        case .workouts: Double(sums.workouts)
        }
    }

    public func axisLabel(_ units: UnitSystem) -> String {
        switch self {
        case .volume: WorkoutRules.weightUnit(units)
        case .time: "minutes"
        case .sets, .reps, .workouts: rawValue.lowercased()
        }
    }

    public func text(_ sums: WorkoutTotalsDTO.Sums, _ units: UnitSystem, locale: Locale = .current) -> String {
        switch self {
        case .volume: Self.volumeText(sums.volumeKg, units, locale: locale)
        case .sets: Self.count(sums.sets, "set", locale)
        case .reps: Self.count(sums.reps, "rep", locale)
        case .time: WorkoutRules.timeText(sums.durationSeconds)
        case .workouts: Self.count(sums.workouts, "workout", locale)
        }
    }

    /// Everything there is of it: "3 workouts · 24 sets · 180 reps · 4,200 kg · 12:30".
    public static func summary(_ sums: WorkoutTotalsDTO.Sums, _ units: UnitSystem, locale: Locale = .current) -> String {
        [WorkoutMeasure.workouts, .sets, .reps, .volume, .time]
            .filter { $0.amount(sums, units) > 0 }
            .map { $0.text(sums, units, locale: locale) }
            .joined(separator: " · ")
    }

    /// To the whole kilogram or pound: it's thousands of them.
    static func volumeText(_ kg: Double, _ units: UnitSystem, locale: Locale) -> String {
        let value = WorkoutRules.weight(kg, units).formatted(.number.precision(.fractionLength(0)).locale(locale))
        return "\(value) \(WorkoutRules.weightUnit(units))"
    }

    private static func count(_ number: Int, _ what: String, _ locale: Locale) -> String {
        "\(number.formatted(.number.locale(locale))) \(what)\(number == 1 ? "" : "s")"
    }
}

public extension ExerciseProgressDTO {
    /// What a progress chart can follow from day to day, in the order they're preferred.
    enum Line: String, CaseIterable, Sendable {
        case oneRepMax = "Estimated one-rep max", heaviest = "Heaviest set", longest = "Longest set", mostReps = "Most reps in a set"

        func value(_ day: Day) -> Double? {
            switch self {
            case .oneRepMax: day.oneRepMaxKg
            case .heaviest: day.heaviestKg
            case .longest: day.longestSeconds.map(Double.init)
            case .mostReps: day.mostReps.map(Double.init)
            }
        }

        public func amount(_ day: Day, _ units: UnitSystem) -> Double? {
            guard let value = value(day) else { return nil }
            return isWeight ? WorkoutRules.weight(value, units) : value
        }

        var isWeight: Bool { self == .oneRepMax || self == .heaviest }

        public func axisLabel(_ units: UnitSystem) -> String {
            switch self {
            case .oneRepMax, .heaviest: WorkoutRules.weightUnit(units)
            case .longest: "seconds"
            case .mostReps: "reps"
            }
        }
    }

    /// The one most days have, as the web app picks it; nil when none has two days to compare.
    var line: Line? {
        let counted = Line.allCases.map { line in (line, days.count { line.value($0) != nil }) }
        guard let most = counted.map(\.1).max(), most > 1 else { return nil }
        return counted.first { $0.1 == most }?.0
    }

    /// The best sets there are, each with what it's the best at and how it reads.
    func bests(_ units: UnitSystem, locale: Locale = .current) -> [ShownBest] {
        func text(_ best: Best) -> String { WorkoutRules.text(best.set, units, locale: locale) }
        let estimate = oneRepMax.flatMap { best in
            best.oneRepMaxKg.map { kg in
                let weight = WorkoutRules.weight(kg, units).formatted(.number.precision(.fractionLength(0...1)).locale(locale))
                return ShownBest(
                    title: Line.oneRepMax.rawValue, text: "\(weight) \(WorkoutRules.weightUnit(units))", set: text(best), best: best
                )
            }
        }
        return [
            heaviest.map { ShownBest(title: Line.heaviest.rawValue, text: text($0), best: $0) },
            estimate,
            mostReps.map { ShownBest(title: Line.mostReps.rawValue, text: text($0), best: $0) },
            longest.map { ShownBest(title: Line.longest.rawValue, text: text($0), best: $0) }
        ].compactMap(\.self)
    }

    struct ShownBest: Identifiable, Equatable, Sendable {
        public var title: String
        public var text: String
        /// The set an estimate is from.
        public var set: String?
        public var best: Best

        public var id: String { title }
    }
}
