import Foundation

/// What the Home Screen widget shows: today's steps toward the goal and this week's activities,
/// as Home works them out (``HomeSummary``). The app writes it to a file in its app group after
/// each sync (`AppModel.updateWidget`), and the widget, a process of its own that can't open the
/// app's store, reads it. Steps are a health value: the file stays on the phone, in the app
/// group's container, and is deleted at log out.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    /// The widget's kind, which the app names to reload it.
    public static let widgetKind = "TerminatorToday"

    /// The file's name in the app group's container.
    public static let fileName = "WidgetSnapshot.json"

    /// The app group the app and the widget share, from the running target's Info.plist
    /// (`TerminatorAppGroup`, set from the bundle id prefix in project.yml): nil without one.
    public static var appGroup: String? {
        Bundle.main.object(forInfoDictionaryKey: "TerminatorAppGroup") as? String
    }

    /// Where the snapshot is kept: in the app group's container, which both can reach. Nil when
    /// the group isn't there (a build signed without it).
    public static func url(appGroup: String? = appGroup) -> URL? {
        guard let appGroup, !appGroup.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        return container.appending(path: fileName)
    }

    /// When the app wrote it.
    public var madeAt: Date
    /// The phone's day it was made on: its steps are that day's.
    public var day: DayKey
    /// That day's steps from Apple Health's daily totals, or nil with none yet.
    public var steps: Int?
    public var stepGoal: Int?
    /// "metric" or "imperial", the account's units.
    public var units: String
    /// The week its totals are for (starting on the account's week start), as Home's.
    public var weekStart: Date
    public var weekEnd: Date
    public var week: Sums
    /// Each sport's this week, runs of every kind as one, most time first.
    public var sports: [Sums]
    /// Every sport in the cache, as Home counts them (runs as one), for the widget's choice of
    /// sports. Nil in a snapshot written before 0.35.0 (until the app writes it again).
    public var sportsDone: [String]?

    public init(
        madeAt: Date, day: DayKey, steps: Int?, stepGoal: Int?, units: String, weekStart: Date, weekEnd: Date,
        week: Sums, sports: [Sums], sportsDone: [String]? = nil
    ) {
        self.madeAt = madeAt
        self.day = day
        self.steps = steps
        self.stepGoal = stepGoal
        self.units = units
        self.weekStart = weekStart
        self.weekEnd = weekEnd
        self.week = week
        self.sports = sports
        self.sportsDone = sportsDone
    }

    /// A count and its sums, for the week or one sport in it.
    public struct Sums: Codable, Sendable, Equatable, Identifiable {
        /// The sport (a ``SportGroup``'s name for runs), or nil for the whole week.
        public var sport: String?
        public var count: Int
        public var distanceMeters: Double
        public var movingTimeSeconds: Int

        public var id: String { sport ?? "" }

        /// Whether nothing was counted.
        public var isEmpty: Bool { count < 1 }

        public init(sport: String?, count: Int, distanceMeters: Double, movingTimeSeconds: Int) {
            self.sport = sport
            self.count = count
            self.distanceMeters = distanceMeters
            self.movingTimeSeconds = movingTimeSeconds
        }

        /// "12.3 km · 1h 05m", as Home writes a week's sums: only what's more than nothing.
        public func amounts(units: UnitSystem) -> String {
            var parts: [String] = []
            if distanceMeters > 0 { parts.append(DisplayFormat.distance(meters: distanceMeters, system: units)) }
            if movingTimeSeconds > 0 { parts.append(DisplayFormat.duration(seconds: movingTimeSeconds)) }
            return parts.joined(separator: " · ")
        }

        /// "Running", "Weight Training", as Home names them.
        public var name: String { SportType.displayName(sport) }

        init(_ totals: HomeSummary.Totals) {
            self.init(
                sport: totals.sport, count: totals.count, distanceMeters: totals.distanceMeters,
                movingTimeSeconds: totals.movingTimeSeconds
            )
        }
    }

    /// Home's week and sports for `activities`, the ones started in `week`, and that day's steps.
    /// `sportsDone`: every activity's sport type in the cache, whenever it was.
    public init(
        madeAt: Date, steps: Int?, stepGoal: Int?, units: UnitSystem, week: DateInterval,
        activities: [HomeSummary.Amounts], sportsDone: [String?] = [], calendar: Calendar = .current
    ) {
        let (total, sports) = HomeSummary.totals(of: activities)
        self.init(
            madeAt: madeAt, day: DayKey(date: madeAt, calendar: calendar), steps: steps, stepGoal: stepGoal,
            units: units.rawValue, weekStart: week.start, weekEnd: week.end, week: Sums(total),
            sports: sports.map(Sums.init),
            sportsDone: Set(sportsDone.compactMap(SportGroup.countedAs).filter { !$0.isEmpty }).sorted()
        )
    }

    /// What the widget shows of the week: with no sports `chosen`, the whole week and its sports
    /// (most time first); with some, only those, in the order chosen, each even with nothing this
    /// week, and the week's count and sums only theirs.
    public func shown(chosen: [String]) -> (week: Sums, sports: [Sums]) {
        guard !chosen.isEmpty else { return (week, sports) }
        var seen = Set<String>()
        let picked = chosen.filter { seen.insert($0).inserted }.map { sport in
            sports.first { $0.sport == sport } ?? Sums(sport: sport, count: 0, distanceMeters: 0, movingTimeSeconds: 0)
        }
        let total = Sums(
            sport: nil, count: picked.reduce(0) { $0 + $1.count },
            distanceMeters: picked.reduce(0) { $0 + $1.distanceMeters },
            movingTimeSeconds: picked.reduce(0) { $0 + $1.movingTimeSeconds }
        )
        return (total, picked)
    }

    /// The sports the widget offers to choose, as Home counts them: the groups (Running), then the
    /// common sports not in one, then any other sport done, by name.
    public static func sportChoices(sportsDone: [String]) -> [String] {
        let common = SportGroup.all.map(\.name) + SportType.common.compactMap(SportGroup.countedAs)
        var seen = Set<String>()
        let first = common.filter { seen.insert($0).inserted }
        let others = Set(sportsDone).subtracting(seen).sorted { SportType.displayName($0) < SportType.displayName($1) }
        return first + others
    }

    public var unitSystem: UnitSystem { UnitSystem(rawValue: units) ?? .metric }

    /// Whether `other` shows the same, whenever it was made: the app reloads the widget only when
    /// it doesn't, since iOS limits how often a widget reloads from the background.
    public func showsTheSame(as other: WidgetSnapshot?) -> Bool {
        guard var other else { return false }
        other.madeAt = madeAt
        return other == self
    }

    /// Its steps if it was made today; nil once the day has turned, since they'd be yesterday's.
    public func steps(at now: Date, calendar: Calendar = .current) -> Int? {
        isToday(now, calendar: calendar) ? steps : nil
    }

    /// Whether it was made on `now`'s day.
    public func isToday(_ now: Date, calendar: Calendar = .current) -> Bool {
        day == DayKey(date: now, calendar: calendar)
    }

    /// Whether its week is `now`'s: once the week has turned, its totals are last week's.
    public func isThisWeek(_ now: Date) -> Bool {
        now >= weekStart && now < weekEnd
    }

    /// The next moment what it shows goes out of date by itself: the next midnight (its steps),
    /// and never later than the end of its week.
    public func nextChange(after now: Date, calendar: Calendar = .current) -> Date {
        let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 3600)
        return isThisWeek(now) ? min(midnight, weekEnd) : midnight
    }

    /// The snapshot in the file at `url`, or nil when there's none (logged out, never synced) or
    /// it can't be read.
    public static func read(from url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoding.makeDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Writes it to `url` in one go, so the widget never reads half a file. Protected until the
    /// phone's first unlock after a restart, like the store, so the widget can still read it on
    /// a locked phone.
    public func write(to url: URL) throws {
        let data = try JSONCoding.makeEncoder().encode(self)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
