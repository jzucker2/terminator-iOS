import Foundation

/// How far back a Health chart goes. Charts are drawn from the cache, which keeps the last 366
/// days of daily totals and the newest 500 measurements (``SyncEngine/Limits``), so "All" is
/// what's cached, not everything the server has.
public enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case month, threeMonths, year, all

    public var id: Self { self }

    /// The picker's label.
    public var label: String {
        switch self {
        case .month: "1M"
        case .threeMonths: "3M"
        case .year: "1Y"
        case .all: "All"
        }
    }

    /// The first day shown (its start, in `calendar`), or nil for all of them.
    public func start(now: Date, calendar: Calendar) -> Date? {
        let months: Int? = switch self {
        case .month: 1
        case .threeMonths: 3
        case .year: 12
        case .all: nil
        }
        guard let months, let then = calendar.date(byAdding: .month, value: -months, to: now) else { return nil }
        return calendar.startOfDay(for: then)
    }
}

/// A chart's point: a value at a time, in the units it's shown in. Its id is its place in its
/// chart, not its time: two measurements can share a time, and Swift Charts would drop one of
/// two points with the same id.
public struct ChartPoint: Equatable, Sendable, Identifiable {
    public let id: Int
    public let date: Date
    public let value: Double

    public init(id: Int = 0, date: Date, value: Double) {
        self.id = id
        self.date = date
        self.value = value
    }
}

/// A day's totals, as a chart reads them (from a ``CachedDay``).
public struct DayTotals: Equatable, Sendable {
    public var date: Date
    public var steps: Int?
    public var distanceMeters: Double?
    public var flightsClimbed: Int?
    public var activeEnergyKcal: Double?

    public init(
        date: Date, steps: Int? = nil, distanceMeters: Double? = nil, flightsClimbed: Int? = nil, activeEnergyKcal: Double? = nil
    ) {
        self.date = date
        self.steps = steps
        self.distanceMeters = distanceMeters
        self.flightsClimbed = flightsClimbed
        self.activeEnergyKcal = activeEnergyKcal
    }
}

extension CachedDay {
    /// Its totals, for a chart. Its date is worked out again from its day ("2026-12-17"): the
    /// stored one is that day's midnight where the phone was when the row was first saved, which a
    /// later time zone would put on another day.
    public func totals(timeZone: TimeZone = .current) -> DayTotals {
        let date = HealthChart.midnight(ofDay: dayKey, timeZone: timeZone) ?? date
        return DayTotals(
            date: date, steps: steps, distanceMeters: distanceMeters, flightsClimbed: flightsClimbed, activeEnergyKcal: activeEnergyKcal
        )
    }
}

/// The daily totals a chart can show.
public enum DailyChartKind: String, CaseIterable, Identifiable, Sendable {
    case steps, distance, flights, activeEnergy

    public var id: Self { self }

    public var label: String {
        switch self {
        case .steps: "Steps"
        case .distance: "Distance"
        case .flights: "Flights"
        case .activeEnergy: "Energy"
        }
    }

    /// The day's value in the units shown: steps, kilometres or miles, flights, kcal.
    public func value(of day: DayTotals, system: UnitSystem) -> Double? {
        switch self {
        case .steps: day.steps.map(Double.init)
        case .distance: day.distanceMeters.map { $0 / (system == .metric ? 1000 : 1609.344) }
        case .flights: day.flightsClimbed.map(Double.init)
        case .activeEnergy: day.activeEnergyKcal
        }
    }

    /// "8,412 steps", "6.2 km", "12 flights", "410 kcal", with numbers as `locale` writes them.
    public func formatted(_ value: Double, system: UnitSystem, locale: Locale = .current) -> String {
        let whole = Int(value.rounded()).formatted(.number.locale(locale))
        return switch self {
        case .steps: "\(whole) steps"
        case .distance: "\(value.formatted(.number.precision(.fractionLength(1)).locale(locale))) \(system == .metric ? "km" : "mi")"
        case .flights: "\(whole) flights"
        case .activeEnergy: "\(whole) kcal"
        }
    }
}

/// What the Health tab's charts draw, worked out from the cache.
public enum HealthChart {
    /// One kind's measurements (their times and stored values) in `range`, oldest first, in the
    /// user's units.
    public static func points(
        _ measurements: [(date: Date, storedValue: Double)], kind: HealthMeasurementKind, system: UnitSystem,
        range: ChartRange, now: Date, calendar: Calendar = .current
    ) -> [ChartPoint] {
        let start = range.start(now: now, calendar: calendar) ?? .distantPast
        let unit = kind.entryUnit(for: system)
        return measurements
            .filter { measurement in measurement.date >= start }
            .sorted { $0.date < $1.date }
            .enumerated()
            .map { index, measurement in
                ChartPoint(id: index, date: measurement.date, value: kind.fromStoredUnit(value: measurement.storedValue, to: unit))
            }
    }

    /// One daily total for each day in `range` that has it, oldest first.
    public static func points(
        _ days: [DayTotals], kind: DailyChartKind, system: UnitSystem,
        range: ChartRange, now: Date, calendar: Calendar = .current
    ) -> [ChartPoint] {
        let start = range.start(now: now, calendar: calendar) ?? .distantPast
        return days
            .filter { day in day.date >= start }
            .sorted { $0.date < $1.date }
            .compactMap { day in kind.value(of: day, system: system).map { (date: day.date, value: $0) } }
            .enumerated()
            .map { index, point in ChartPoint(id: index, date: point.date, value: point.value) }
    }

    /// The start of a day the server names ("2026-12-17") in `timeZone`. The server's days are
    /// Gregorian whatever the phone's calendar is: read in a Japanese or Buddhist one, "2026" would
    /// be a year of its era.
    public static func midnight(ofDay key: String, timeZone: TimeZone) -> Date? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        return DayKey(rawValue: key)?.date(calendar: gregorian)
    }

    /// Whether a change is nothing at the one decimal the charts write it with.
    public static func isNoChange(_ change: Double) -> Bool {
        (change * 10).rounded() == 0
    }

    /// The last point's value less the first's, or nil with fewer than two.
    public static func change(_ points: [ChartPoint]) -> Double? {
        guard points.count > 1, let first = points.first, let last = points.last else { return nil }
        return last.value - first.value
    }

    /// The points' average, or nil with none.
    public static func average(_ points: [ChartPoint]) -> Double? {
        points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count)
    }

    /// How many of the points reach `goal`.
    public static func daysMeeting(_ goal: Int, in points: [ChartPoint]) -> Int {
        points.count { $0.value >= Double(goal) }
    }
}

extension HealthMeasurementKind {
    /// "81.5 kg": a value already in the user's units (a chart's).
    public func formatted(displayValue value: Double, system: UnitSystem, locale: Locale = .current) -> String {
        let unit = entryUnit(for: system)
        let number = value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return unit == "count" ? number : "\(number) \(unit)"
    }
}
