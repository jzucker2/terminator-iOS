import Foundation

/// What Activities is narrowed to: sport types, gear and a date range, each "any of"; empty sets
/// mean all. The same filter narrows the cached list (``matches(sportType:gearID:startDate:now:calendar:)``)
/// and is sent with `GET /activities/totals` (as the server's list, count and totals share them),
/// so the totals add up what the filter matches (the list's search narrows only the list).
public struct ActivityFilter: Sendable, Equatable, Hashable, Codable {
    /// The server's word for an activity without a sport type.
    public static let noSport = "unknown"
    /// The server's word for an activity without gear.
    public static let noGear = "none"

    /// Sport types, and sport groups by name (``SportGroup``: "Running", every kind of run), as
    /// the server's web app offers them since its 0.72.0. A group's name is never a sport type.
    public var sportTypes: Set<String> {
        didSet { matchedSportTypes = Self.expand(sportTypes) }
    }
    public var gearIDs: Set<String>
    public var dates: DateRange

    /// The sport types chosen, each group's in place of its name: what the list matches, and what
    /// Totals sends, since the server's `GET /activities/totals` takes sport types only (its web
    /// app turns a group into its types before asking too). Worked out when they change, not for
    /// each activity matched (the list can hold thousands since 0.29.0).
    public private(set) var matchedSportTypes: Set<String>

    public init(sportTypes: Set<String> = [], gearIDs: Set<String> = [], dates: DateRange = .all) {
        self.sportTypes = sportTypes
        self.gearIDs = gearIDs
        self.dates = dates
        matchedSportTypes = Self.expand(sportTypes)
    }

    private static func expand(_ sports: Set<String>) -> Set<String> {
        Set(sports.flatMap { SportGroup.named($0)?.sportTypes ?? [$0] })
    }

    private enum CodingKeys: String, CodingKey {
        case sportTypes, gearIDs, dates
    }

    /// As it was saved on the phone (``save(in:)``). A date range this version doesn't know is all.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sportTypes: try container.decode(Set<String>.self, forKey: .sportTypes),
            gearIDs: try container.decode(Set<String>.self, forKey: .gearIDs),
            dates: DateRange(rawValue: try container.decode(String.self, forKey: .dates)) ?? .all
        )
    }

    static let defaultsKey = "activities.filter"

    /// The filter as it was left, or none.
    public static func saved(in defaults: UserDefaults) -> ActivityFilter {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(ActivityFilter.self, from: $0) } ?? ActivityFilter()
    }

    /// Remembers it for the next launch; an empty one is forgotten.
    public func save(in defaults: UserDefaults) {
        defaults.set(isEmpty ? nil : try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }

    public var isEmpty: Bool { sportTypes.isEmpty && gearIDs.isEmpty && dates == .all }

    /// The filter's word for an activity's sport: ``noSport`` for none, or a blank one.
    public static func sport(_ sportType: String?) -> String {
        guard let sportType, !sportType.isEmpty else { return noSport }
        return sportType
    }

    /// The filter's word for an activity's gear: ``noGear`` for none.
    public static func gear(_ gearID: String?) -> String {
        guard let gearID, !gearID.isEmpty else { return noGear }
        return gearID
    }

    /// Whether an activity shows, as the server would match it.
    public func matches(
        sportType: String?, gearID: String?, startDate: Date?, now: Date = .now, calendar: Calendar = .current
    ) -> Bool {
        if !sportTypes.isEmpty, !matchedSportTypes.contains(Self.sport(sportType)) { return false }
        if !gearIDs.isEmpty, !gearIDs.contains(Self.gear(gearID)) { return false }
        if let after = dates.after(now: now, calendar: calendar) {
            guard let startDate, startDate >= after else { return false }
        }
        return true
    }

    /// Whether an activity as old as `date`, or older, could match: not once `date` is before the
    /// dates chosen. Sports and gear rule nothing out by age. `date` nil: not known, so one could.
    public func mayMatch(asOldAs date: Date?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let date, let after = dates.after(now: now, calendar: calendar) else { return true }
        return date >= after
    }

    /// `sport_type`, `gear_id` (each repeated, sorted) and `after`, for the server's filters.
    func query(now: Date = .now, calendar: Calendar = .current) -> [URLQueryItem] {
        var items = matchedSportTypes.sorted().map { URLQueryItem(name: "sport_type", value: $0) }
            + gearIDs.sorted().map { URLQueryItem(name: "gear_id", value: $0) }
        if let after = dates.after(now: now, calendar: calendar) {
            // With its offset, so the server doesn't read it in its own time zone.
            items.append(URLQueryItem(name: "after", value: after.formatted(.iso8601)))
        }
        return items
    }

    /// How far back Activities reaches.
    public enum DateRange: String, Sendable, CaseIterable, Hashable, Codable {
        case all, last4Weeks, last3Months, last12Months, thisYear

        public var title: String {
            switch self {
            case .all: "All time"
            case .last4Weeks: "Last 4 weeks"
            case .last3Months: "Last 3 months"
            case .last12Months: "Last 12 months"
            case .thisYear: "This year"
            }
        }

        /// The start of its first day; nil for all time. Today counts as one of the days.
        public func after(now: Date = .now, calendar: Calendar = .current) -> Date? {
            let today = calendar.startOfDay(for: now)
            switch self {
            case .all: return nil
            case .last4Weeks: return calendar.date(byAdding: .day, value: -27, to: today)
            case .last3Months: return calendar.date(byAdding: .month, value: -3, to: today)
                .flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
            case .last12Months: return calendar.date(byAdding: .year, value: -1, to: today)
                .flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
            case .thisYear: return calendar.dateInterval(of: .year, for: now)?.start
            }
        }
    }
}

/// `GET /activities/totals`: sums per week, month or year, oldest first, empty periods left out.
public struct ActivityTotalsDTO: Codable, Sendable, Equatable {
    public enum Period: String, Codable, Sendable, CaseIterable, Hashable {
        case week, month, year
    }

    public var period: Period
    /// "monday" or "sunday": the first day of a week's bucket.
    public var weekStart: String
    public var buckets: [Bucket]
    public var total: Sums
    /// The Garmin devices that recorded any of the activities summed, which Garmin asks totals
    /// built from its data to name. Sorted; empty if none.
    public var garminDevices: [String]

    public init(period: Period, weekStart: String, buckets: [Bucket], total: Sums, garminDevices: [String] = []) {
        self.period = period
        self.weekStart = weekStart
        self.buckets = buckets
        self.total = total
        self.garminDevices = garminDevices
    }

    private enum CodingKeys: String, CodingKey {
        case period, buckets, total
        case weekStart = "week_start"
        case garminDevices = "garmin_devices"
    }

    /// The calendar its periods follow: `calendar` (the account's time zone on the server, else
    /// the server's; as far as the app knows, the phone's) with weeks starting on the answer's `week_start`, which may differ
    /// from the phone's locale. A chart binning by week must use it, or a bucket can fall in
    /// the neighbouring week.
    public func calendar(_ calendar: Calendar = .current) -> Calendar {
        var calendar = calendar
        calendar.firstWeekday = weekStart == "sunday" ? 1 : 2
        return calendar
    }

    /// One sum per period, its sports added together, oldest first: what a by-sport answer adds
    /// up to per week, month or year.
    public var periods: [(start: DayKey, sums: Sums)] {
        var byStart: [DayKey: Sums] = [:]
        for bucket in buckets {
            byStart[bucket.start, default: Sums()] += bucket.sums
        }
        return byStart.sorted { $0.key < $1.key }.map { (start: $0.key, sums: $0.value) }
    }

    public struct Sums: Codable, Sendable, Hashable {
        public var count: Int
        public var distanceMeters: Double
        public var movingTimeSeconds: Int
        public var elevationGainMeters: Double

        public init(count: Int = 0, distanceMeters: Double = 0, movingTimeSeconds: Int = 0, elevationGainMeters: Double = 0) {
            self.count = count
            self.distanceMeters = distanceMeters
            self.movingTimeSeconds = movingTimeSeconds
            self.elevationGainMeters = elevationGainMeters
        }

        public static func += (lhs: inout Sums, rhs: Sums) {
            lhs.count += rhs.count
            lhs.distanceMeters += rhs.distanceMeters
            lhs.movingTimeSeconds += rhs.movingTimeSeconds
            lhs.elevationGainMeters += rhs.elevationGainMeters
        }

        private enum CodingKeys: String, CodingKey {
            case count
            case distanceMeters = "distance_m"
            case movingTimeSeconds = "moving_time_s"
            case elevationGainMeters = "total_elevation_gain_m"
        }
    }

    /// What each period's total is split by, if anything: one at a time, as the server takes them.
    /// By preset, an activity counts when it was renamed with one or its name is one (ignoring
    /// case and spacing), and the rest are left out, totals included.
    public enum Split: String, CaseIterable, Sendable, Hashable {
        case none, sport, preset
    }

    public struct Bucket: Codable, Sendable, Hashable {
        /// The period's first day, in the server's time zone.
        public var start: DayKey
        /// Set when asked by sport ("unknown" for none).
        public var sportType: String?
        /// Set when asked by name preset (the server's 0.14.0): the preset, spelled as in the
        /// user's presets.
        public var preset: String?
        public var sums: Sums

        public init(start: DayKey, sportType: String? = nil, preset: String? = nil, sums: Sums) {
            self.start = start
            self.sportType = sportType
            self.preset = preset
            self.sums = sums
        }

        private enum CodingKeys: String, CodingKey {
            case start, preset
            case sportType = "sport_type"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            start = try container.decode(DayKey.self, forKey: .start)
            sportType = try container.decodeIfPresent(String.self, forKey: .sportType)
            preset = try container.decodeIfPresent(String.self, forKey: .preset)
            sums = try Sums(from: decoder)  // the sums are the bucket's own keys
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(start, forKey: .start)
            try container.encodeIfPresent(sportType, forKey: .sportType)
            try container.encodeIfPresent(preset, forKey: .preset)
            try sums.encode(to: encoder)
        }
    }
}

public extension API {
    /// Totals per `period`, one bucket per period (and per sport or name preset, with `split`),
    /// of the activities `filter` matches. Weeks start on the user's preference. Online only.
    static func activityTotals(
        period: ActivityTotalsDTO.Period, split: ActivityTotalsDTO.Split = .none,
        filter: ActivityFilter = ActivityFilter(), now: Date = .now, calendar: Calendar = .current
    ) -> Endpoint<ActivityTotalsDTO> {
        var query = [URLQueryItem(name: "period", value: period.rawValue)]
        switch split {
        case .none: break
        case .sport: query.append(URLQueryItem(name: "by_sport", value: "true"))
        case .preset: query.append(URLQueryItem(name: "by_preset", value: "true"))
        }
        return Endpoint(.get, "activities/totals", query: query + filter.query(now: now, calendar: calendar))
    }
}
