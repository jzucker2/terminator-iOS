import Foundation

/// Home's last weeks, as the server's web Home has them (its 0.72.0): each sport this week against
/// the whole of last week, and a small chart of its main sports over the last 8 weeks. Worked out
/// from the cache like the week itself, not read from `GET /home`'s `recent_weeks` (which has the
/// same sums), so it shows offline and with changes still queued.
extension HomeSummary {
    /// How many weeks the chart shows, this one included (the server's `RECENT_WEEKS`).
    public static let recentWeekCount = 8
    /// At most this many sports get a chart, so Home stays calm (the server's `TREND_SPORTS`).
    public static let trendSports = 3

    /// The `count` weeks ending with `week`, oldest first, each starting on the same weekday.
    public static func weeks(
        endingWith week: DateInterval, count: Int = recentWeekCount, calendar: Calendar = .current
    ) -> [DateInterval] {
        var calendar = calendar
        calendar.firstWeekday = calendar.component(.weekday, from: week.start)
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .weekOfYear, value: -back, to: week.start).flatMap {
                calendar.dateInterval(of: .weekOfYear, for: $0)
            }
        }
    }

    /// One week's totals, all together and per sport.
    public struct Week: Sendable, Equatable {
        public var interval: DateInterval
        public var total: Totals
        public var sports: [Totals]

        /// A sport's totals that week (a group's, for runs), if it had any.
        public func sport(_ name: String?) -> Totals? {
            sports.first { $0.sport == name }
        }
    }

    /// Each of `weeks`' totals, from activities with their starts.
    public static func totals(of activities: [(start: Date?, amounts: Amounts)], in weeks: [DateInterval]) -> [Week] {
        weeks.map { week in
            let (total, sports) = totals(of: activities.filter { isIn(week, start: $0.start) }.map(\.amounts))
            return Week(interval: week, total: total, sports: sports)
        }
    }

    /// What two weeks of a sport are compared by.
    public enum Measure: Sendable, Equatable {
        case distance, time

        /// Distance if any of them has some, else time (yoga has none).
        public init(_ sums: [Totals?]) {
            self = sums.contains { ($0?.distanceMeters ?? 0) > 0 } ? .distance : .time
        }

        public func value(_ totals: Totals?) -> Double {
            switch self {
            case .distance: totals?.distanceMeters ?? 0
            case .time: Double(totals?.movingTimeSeconds ?? 0)
            }
        }

        public func formatted(_ value: Double, units: UnitSystem) -> String {
            switch self {
            case .distance: DisplayFormat.distance(meters: value, system: units)
            case .time: DisplayFormat.duration(seconds: Int(value.rounded()))
            }
        }
    }

    /// A sport's week against the week before, in words: "▲ 7.00 km vs last week", "▼ 30:00 vs
    /// last week", "Same as last week", or "None last week" when it had none then. Compared by
    /// distance, or time for a sport without any; "same" when the difference shows as nothing.
    public static func versus(_ this: Totals?, before: Totals?, units: UnitSystem) -> String {
        guard let before, !before.isEmpty else { return "None last week" }
        let measure = Measure([this, before])
        let delta = measure.value(this) - measure.value(before)
        let shown = measure.formatted(abs(delta), units: units)
        if shown == measure.formatted(0, units: units) { return "Same as last week" }
        return "\(delta > 0 ? "▲" : "▼") \(shown) vs last week"
    }

    /// One sport's chart: its value each week, oldest first, the last being this week's.
    public struct Trend: Sendable, Equatable, Identifiable {
        public var sport: String
        public var measure: Measure
        public var values: [Double]

        public var id: String { sport }
    }

    /// The sports with the most activities over `weeks` (runs together), at most `limit`, most
    /// first and then by name, each by its distance (or, without any, its time) a week.
    public static func trends(_ weeks: [Week], limit: Int = trendSports) -> [Trend] {
        var counts: [String: Int] = [:]
        for week in weeks {
            for sport in week.sports { counts[sport.id, default: 0] += sport.count }
        }
        let ranked = counts.keys.sorted { (counts[$1] ?? 0, $0) < (counts[$0] ?? 0, $1) }.prefix(limit)
        return ranked.map { name in
            let sums = weeks.map { $0.sport(name) }
            let measure = Measure(sums)
            return Trend(sport: name, measure: measure, values: sums.map(measure.value))
        }
    }
}

extension CachedActivity {
    /// What this activity adds to Home's totals.
    public var amounts: HomeSummary.Amounts {
        HomeSummary.Amounts(
            sport: sportType, distanceMeters: distanceMeters, movingTimeSeconds: movingTimeSeconds,
            elevationGainMeters: elevationGainMeters
        )
    }
}
