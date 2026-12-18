import Foundation

/// What Home works out from the cache: the week's range and its totals. Worked out on the
/// phone rather than asked of the server, so Home opens at once and offline. The week starts on
/// the user's chosen day (`week_start`), in the phone's calendar and time zone; the server's web
/// app uses its own time zone, so the two can differ near midnight when they're far apart.
public enum HomeSummary {
    /// The week holding `date`, starting on `firstWeekday` (Sunday 1, Monday 2).
    public static func week(containing date: Date, firstWeekday: Int, calendar: Calendar = .current) -> DateInterval {
        var calendar = calendar
        calendar.firstWeekday = firstWeekday
        return calendar.dateInterval(of: .weekOfYear, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 24 * 3600)
    }

    /// How far back Home looks for activities missing something (shoes, a name, a preset).
    public static let needsDoingDays = 7.0

    /// Whether a start falls in the week. Not `DateInterval.contains`, which counts the end:
    /// the next week's first moment.
    public static func isIn(_ week: DateInterval, start: Date?) -> Bool {
        guard let start else { return false }
        return start >= week.start && start < week.end
    }

    /// What one activity adds to the totals.
    public struct Amounts: Sendable, Equatable {
        public var sport: String?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Int?
        public var elevationGainMeters: Double?

        public init(sport: String?, distanceMeters: Double?, movingTimeSeconds: Int?, elevationGainMeters: Double?) {
            self.sport = sport
            self.distanceMeters = distanceMeters
            self.movingTimeSeconds = movingTimeSeconds
            self.elevationGainMeters = elevationGainMeters
        }
    }

    /// A count and its sums, for the week or one sport in it.
    public struct Totals: Sendable, Equatable, Identifiable {
        /// The sport, or nil for the whole week.
        public var sport: String?
        public var count = 0
        public var distanceMeters = 0.0
        public var movingTimeSeconds = 0
        public var elevationGainMeters = 0.0

        public var id: String { sport ?? "" }

        /// Whether nothing was counted.
        public var isEmpty: Bool { count < 1 }

        public init(sport: String? = nil) {
            self.sport = sport
        }

        mutating func add(_ amounts: Amounts) {
            count += 1
            distanceMeters += amounts.distanceMeters ?? 0
            movingTimeSeconds += amounts.movingTimeSeconds ?? 0
            elevationGainMeters += amounts.elevationGainMeters ?? 0
        }
    }

    /// The whole week's totals, and each sport's (runs of every kind together, as one
    /// ``SportGroup``): most time first, then most activities, then by name, so the order holds
    /// still between refreshes.
    public static func totals(of activities: [Amounts]) -> (week: Totals, sports: [Totals]) {
        var week = Totals()
        var sports: [String: Totals] = [:]
        for amounts in activities {
            week.add(amounts)
            let key = SportGroup.countedAs(amounts.sport) ?? ""
            sports[key, default: Totals(sport: key)].add(amounts)
        }
        let ordered = sports.values.sorted {
            ($0.movingTimeSeconds, $0.count, $1.id) > ($1.movingTimeSeconds, $1.count, $0.id)
        }
        return (week, ordered)
    }

    /// The Garmin devices behind activities (their `attribution`s), each once, sorted: Garmin
    /// asks totals built from its devices' data to name them. As the server's `garmin_devices`.
    public static func garminDevices(_ attributions: [String?]) -> [String] {
        Set(attributions.compactMap { $0 }.filter { !$0.isEmpty }).sorted()
    }

    /// The rotation's days from the phone's yesterday to its tomorrow, each with how many days
    /// it is from the phone's today (-1, 0 or 1). Its dates are the phone's days (the pull sends
    /// the phone's time zone), as they were at the last pull: so an answer kept from yesterday
    /// still shows today and tomorrow, named right, and one older shows nothing.
    public static func rotationDays(
        _ rotation: RotationStatusDTO, now: Date, calendar: Calendar = .current
    ) -> [(day: RotationDayDTO, offset: Int)] {
        let today = calendar.startOfDay(for: now)
        return rotation.days.compactMap { day in
            guard let date = day.date.date(calendar: calendar),
                  let offset = calendar.dateComponents([.day], from: today, to: date).day,
                  (-1...1).contains(offset) else { return nil }
            return (day, offset)
        }
    }

    /// How far today's steps are toward the goal, from 0 to 1 (nil without a goal).
    public static func stepProgress(steps: Int?, goal: Int?) -> Double? {
        guard let goal, goal > 0 else { return nil }
        return min(Double(steps ?? 0) / Double(goal), 1)
    }
}
