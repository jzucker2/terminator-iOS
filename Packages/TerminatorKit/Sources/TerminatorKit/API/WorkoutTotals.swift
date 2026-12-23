import Foundation

/// `GET /workouts/totals` (the server's 0.93.0): what the workouts logged add up to, by period
/// (oldest first, empty ones left out), by muscle and by exercise (most volume first).
public struct WorkoutTotalsDTO: Codable, Sendable, Equatable {
    public var period: ActivityTotalsDTO.Period
    /// "monday" or "sunday": the first day of a week's bucket.
    public var weekStart: String
    public var buckets: [Bucket]
    public var total: Sums
    public var muscles: [Muscle]
    public var exercises: [Exercise]

    private enum CodingKeys: String, CodingKey {
        case period, buckets, total, muscles, exercises
        case weekStart = "week_start"
    }

    /// The calendar its periods follow (``ActivityTotalsDTO/calendar(_:)``).
    public func calendar(_ calendar: Calendar = .current) -> Calendar {
        ActivityTotalsDTO(period: period, weekStart: weekStart, buckets: [], total: .init()).calendar(calendar)
    }

    /// Every period from the first to the last, those without a workout too.
    public func everyBucket(_ calendar: Calendar = .current) -> [Bucket] {
        let calendar = self.calendar(calendar)
        guard var date = buckets.first?.start.date(calendar: calendar), let last = buckets.last?.start else { return buckets }
        let step: Calendar.Component = switch period {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        var known = Dictionary(buckets.map { ($0.start, $0) }) { first, _ in first }
        while let next = calendar.date(byAdding: step, value: 1, to: date), known.count < Self.mostBuckets {
            let start = DayKey(date: next, calendar: calendar)
            guard start < last else { break }
            if known[start] == nil { known[start] = Bucket(start: start, sums: Sums()) }
            date = next
        }
        return known.values.sorted { $0.start < $1.start }
    }

    /// A century of weeks: a workout can be logged on a day mistyped by more than that.
    private static let mostBuckets = 5200

    public struct Sums: Codable, Sendable, Hashable {
        /// Not counted for a muscle.
        public var workouts: Int
        public var sets: Int
        public var reps: Int
        /// Reps by weight: a set without a weight adds nothing.
        public var volumeKg: Double
        public var durationSeconds: Int

        public init(workouts: Int = 0, sets: Int = 0, reps: Int = 0, volumeKg: Double = 0, durationSeconds: Int = 0) {
            self.workouts = workouts
            self.sets = sets
            self.reps = reps
            self.volumeKg = volumeKg
            self.durationSeconds = durationSeconds
        }

        private enum CodingKeys: String, CodingKey {
            case workouts, sets, reps
            case volumeKg = "volume_kg"
            case durationSeconds = "duration_s"
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            workouts = try values.decodeIfPresent(Int.self, forKey: .workouts) ?? 0
            sets = try values.decode(Int.self, forKey: .sets)
            reps = try values.decode(Int.self, forKey: .reps)
            volumeKg = try values.decode(Double.self, forKey: .volumeKg)
            durationSeconds = try values.decode(Int.self, forKey: .durationSeconds)
        }
    }

    /// The sums are its own keys, here and in the next two.
    public struct Bucket: Codable, Sendable, Hashable {
        public var start: DayKey
        public var sums: Sums

        private enum CodingKeys: String, CodingKey { case start }

        init(start: DayKey, sums: Sums) { (self.start, self.sums) = (start, sums) }

        public init(from decoder: any Decoder) throws {
            start = try decoder.container(keyedBy: CodingKeys.self).decode(DayKey.self, forKey: .start)
            sums = try Sums(from: decoder)
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(start, forKey: .start)
            try sums.encode(to: encoder)
        }
    }

    /// An exercise counts in full for each muscle it works most.
    public struct Muscle: Codable, Sendable, Hashable, Identifiable {
        public var muscle: String
        /// Sets of exercises that only help it.
        public var helpedSets: Int
        public var sums: Sums

        public var id: String { muscle }

        private enum CodingKeys: String, CodingKey {
            case muscle
            case helpedSets = "helped_sets"
        }

        init(muscle: String, helpedSets: Int = 0, sums: Sums = Sums()) {
            (self.muscle, self.helpedSets, self.sums) = (muscle, helpedSets, sums)
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            muscle = try values.decode(String.self, forKey: .muscle)
            helpedSets = try values.decode(Int.self, forKey: .helpedSets)
            sums = try Sums(from: decoder)
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(muscle, forKey: .muscle)
            try values.encode(helpedSets, forKey: .helpedSets)
            try sums.encode(to: encoder)
        }
    }

    public struct Exercise: Codable, Sendable, Hashable, Identifiable {
        public var exerciseID: UUID
        public var name: String
        public var kind: String
        public var exerciseDeleted: Bool
        /// The credit a pose's licence asks for, shown with it.
        public var attribution: String?
        public var sums: Sums

        public var id: UUID { exerciseID }

        private enum CodingKeys: String, CodingKey {
            case name, kind, attribution
            case exerciseID = "exercise_id"
            case exerciseDeleted = "exercise_deleted"
        }

        init(_ entry: WorkoutEntry, sums: Sums) {
            (exerciseID, name, kind) = (entry.exerciseID, entry.name, entry.kind)
            (exerciseDeleted, attribution) = (entry.exerciseDeleted, entry.attribution)
            self.sums = sums
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            exerciseID = try values.decode(UUID.self, forKey: .exerciseID)
            name = try values.decode(String.self, forKey: .name)
            kind = try values.decode(String.self, forKey: .kind)
            exerciseDeleted = try values.decode(Bool.self, forKey: .exerciseDeleted)
            attribution = try values.decodeIfPresent(String.self, forKey: .attribution)
            sums = try Sums(from: decoder)
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(exerciseID, forKey: .exerciseID)
            try values.encode(name, forKey: .name)
            try values.encode(kind, forKey: .kind)
            try values.encode(exerciseDeleted, forKey: .exerciseDeleted)
            try values.encode(attribution, forKey: .attribution)
            try sums.encode(to: encoder)
        }
    }
}

/// `GET /exercises/{id}/progress` (the server's 0.93.0): an exercise's best sets, and each day
/// it was done, oldest first.
public struct ExerciseProgressDTO: Codable, Sendable, Equatable {
    public var exerciseID: UUID
    public var heaviest: Best?
    public var oneRepMax: Best?
    public var mostReps: Best?
    public var longest: Best?
    public var days: [Day]

    private enum CodingKeys: String, CodingKey {
        case heaviest, longest, days
        case exerciseID = "exercise_id"
        case oneRepMax = "one_rep_max"
        case mostReps = "most_reps"
    }

    /// A set, and the day it was done.
    public struct Best: Codable, Sendable, Equatable {
        public var doneOn: DayKey
        public var workoutID: UUID
        public var reps: Int?
        public var weightKg: Double?
        public var durationSeconds: Int?
        /// The most that could be lifted once, estimated from it.
        public var oneRepMaxKg: Double?

        public var set: WorkoutSet { WorkoutSet(reps: reps, weightKg: weightKg, durationSeconds: durationSeconds) }

        private enum CodingKeys: String, CodingKey {
            case reps
            case doneOn = "done_on"
            case workoutID = "workout_id"
            case weightKg = "weight_kg"
            case durationSeconds = "duration_s"
            case oneRepMaxKg = "one_rep_max_kg"
        }
    }

    public struct Day: Codable, Sendable, Equatable {
        public var doneOn: DayKey
        public var sets: Int
        public var reps: Int
        public var volumeKg: Double
        public var durationSeconds: Int
        public var heaviestKg: Double?
        public var mostReps: Int?
        public var longestSeconds: Int?
        public var oneRepMaxKg: Double?

        private enum CodingKeys: String, CodingKey {
            case sets, reps
            case doneOn = "done_on"
            case volumeKg = "volume_kg"
            case durationSeconds = "duration_s"
            case heaviestKg = "heaviest_kg"
            case mostReps = "most_reps"
            case longestSeconds = "longest_s"
            case oneRepMaxKg = "one_rep_max_kg"
        }
    }
}

public extension API {
    /// Totals per `period` of the workouts done since `first`, of the exercises that work
    /// `muscle` most. Weeks start on the user's preference. Online only.
    static func workoutTotals(
        period: ActivityTotalsDTO.Period, first: DayKey? = nil, muscle: String? = nil
    ) -> Endpoint<WorkoutTotalsDTO> {
        var query = [URLQueryItem(name: "period", value: period.rawValue)]
        if let first { query.append(URLQueryItem(name: "first", value: first.rawValue)) }
        if let muscle { query.append(URLQueryItem(name: "muscle", value: muscle)) }
        return Endpoint(.get, "workouts/totals", query: query)
    }

    static func exerciseProgress(_ id: UUID) -> Endpoint<ExerciseProgressDTO> {
        Endpoint(.get, "exercises/\(id.uuidString.lowercased())/progress")
    }
}
