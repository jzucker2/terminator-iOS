import Foundation

/// How far back "Send older Health data" goes (Settings › Apple Health, 0.30.0). Only daily
/// totals need it: a measurement kind's first read has no anchor, so it already sent everything.
public enum HealthBackfillRange: String, CaseIterable, Sendable, Identifiable, Codable {
    case sixMonths = "6_months"
    case oneYear = "1_year"
    case twoYears = "2_years"
    case everything

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sixMonths: "6 months"
        case .oneYear: "1 year"
        case .twoYears: "2 years"
        case .everything: "Everything"
        }
    }

    /// Months back from today, nil for everything Health has.
    var months: Int? {
        switch self {
        case .sixMonths: 6
        case .oneYear: 12
        case .twoYears: 24
        case .everything: nil
        }
    }

    /// The server refuses a day before 1990, so everything starts there at the earliest.
    public static let oldestDay = DayKey(rawValue: "1990-01-01")!
}

/// A backfill's progress, kept on the phone after each upload, so one stopped (by iOS, going
/// offline, the app quitting) carries on from the oldest day not yet sent. Days go oldest first.
public struct HealthBackfillProgress: Codable, Equatable, Sendable {
    public var range: HealthBackfillRange
    /// The oldest day to send, and the newest (the day it was started).
    public var first: DayKey
    public var last: DayKey
    /// The oldest day not sent yet: past `last` once it's done.
    public var next: DayKey
    /// Daily totals the server took.
    public var sent: Int
    public var finishedAt: Date?

    static let key = "health.backfill"

    public init(range: HealthBackfillRange, first: DayKey, last: DayKey) {
        self.range = range
        self.first = first
        self.last = last
        next = first
        sent = 0
    }

    public var isDone: Bool { next > last }

    public var totalDays: Int { max(0, last.days(since: first) + 1) }

    public var daysDone: Int { min(totalDays, max(0, next.days(since: first))) }

    public static func saved(in defaults: UserDefaults = .standard) -> HealthBackfillProgress? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func save(in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func clear(in defaults: UserDefaults) {
        defaults.removeObject(forKey: key)
    }
}

extension DayKey {
    /// Days are counted by the date alone, in Gregorian GMT, so a clock change never adds or
    /// loses one.
    private static let gmt: Calendar = {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "GMT") ?? .gmt
        return gregorian
    }()

    /// The day `count` days later (earlier when negative).
    public func adding(days count: Int) -> DayKey {
        adding(DateComponents(day: count))
    }

    /// The same day `count` months later (earlier when negative), or the month's last day.
    public func adding(months count: Int) -> DayKey {
        adding(DateComponents(month: count))
    }

    private func adding(_ components: DateComponents) -> DayKey {
        guard let start = date(calendar: Self.gmt), let moved = Self.gmt.date(byAdding: components, to: start) else { return self }
        return DayKey(date: moved, calendar: Self.gmt)
    }

    /// Days from `earlier` to this one.
    public func days(since earlier: DayKey) -> Int {
        guard let from = earlier.date(calendar: Self.gmt), let to = date(calendar: Self.gmt) else { return 0 }
        return Self.gmt.dateComponents([.day], from: from, to: to).day ?? 0
    }
}
