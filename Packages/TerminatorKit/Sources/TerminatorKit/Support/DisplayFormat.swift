import Foundation

/// Formats the API's SI values in the user's units.
public enum DisplayFormat {
    public static func distance(meters: Double, system: UnitSystem) -> String {
        switch system {
        case .metric:
            return "\((meters / 1000).formatted(.number.precision(.fractionLength(2)))) km"
        case .imperial:
            return "\((meters / 1609.344).formatted(.number.precision(.fractionLength(2)))) mi"
        }
    }

    /// A distance in kilometres or miles without its unit, `1.00`, for a column whose heading
    /// names it (a lap's or split's): the last split's `0.04` shows it's a short one. Written as
    /// `locale` writes numbers.
    public static func distanceValue(meters: Double, system: UnitSystem, locale: Locale = .current) -> String {
        let unit = system == .metric ? 1000 : 1609.344
        return (meters / unit).formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    /// Minutes per km or mile without the unit, `5:12`, for a column whose heading names it.
    public static func paceValue(metersPerSecond speed: Double, system: UnitSystem) -> String? {
        guard speed > 0, speed.isFinite else { return nil }
        let unitMeters = system == .metric ? 1000 : 1609.344
        return duration(seconds: Int((unitMeters / speed).rounded()))
    }

    public static func elevation(meters: Double, system: UnitSystem) -> String {
        switch system {
        case .metric:
            return "\(Int(meters.rounded())) m"
        case .imperial:
            return "\(Int((meters / 0.3048).rounded())) ft"
        }
    }

    /// `42:10` or `1:02:03`.
    public static func duration(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// Minutes per km or mile, as `5:12 /km`.
    public static func pace(meters: Double, seconds: Int, system: UnitSystem) -> String? {
        guard meters > 0, seconds > 0 else { return nil }
        let unitMeters = system == .metric ? 1000 : 1609.344
        let perUnit = Int((Double(seconds) / (meters / unitMeters)).rounded())
        return "\(duration(seconds: perUnit)) /\(system == .metric ? "km" : "mi")"
    }

    /// `14 °C` or `58 °F`, whole degrees: a watch's temperature isn't more precise.
    public static func temperature(celsius: Double, system: UnitSystem) -> String {
        switch system {
        case .metric: "\(Int(celsius.rounded())) °C"
        case .imperial: "\(Int((celsius * 9 / 5 + 32).rounded())) °F"
        }
    }

    /// A lap's or split's pace from its average speed (m/s), as `5:12 /km`.
    public static func pace(metersPerSecond speed: Double, system: UnitSystem) -> String? {
        guard speed > 0, speed.isFinite else { return nil }
        let unitMeters = system == .metric ? 1000 : 1609.344
        return pace(meters: unitMeters, seconds: Int((unitMeters / speed).rounded()), system: system)
    }

    /// Whether a date is today, in the phone's calendar and time zone, as the lists' dates are.
    public static func isToday(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.isDate(date, inSameDayAs: now)
    }

    /// "Today" for today, so today's rows say so in words (not by their tint alone); otherwise
    /// the date in `format`.
    public static func day(
        _ date: Date, format: Date.FormatStyle, now: Date = .now, calendar: Calendar = .current
    ) -> String {
        isToday(date, now: now, calendar: calendar) ? "Today" : date.formatted(format)
    }

    /// When gear was last used, for its row: "Last used today", "Last used Dec 16", or with the
    /// year when it isn't this one ("Last used Mar 3, 2025").
    public static func lastUsed(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { format = format.year() }
        format.timeZone = calendar.timeZone
        return "Last used " + (isToday(date, now: now, calendar: calendar) ? "today" : date.formatted(format))
    }

    /// When something started, in the phone's time zone and clock: "Today 7:42 AM", or
    /// "Mon, Dec 14 7:42 AM" (as the locale writes them).
    public static func start(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        var time = Date.FormatStyle.dateTime.hour().minute()
        time.timeZone = calendar.timeZone
        var dayFormat = Date.FormatStyle.dateTime.weekday(.abbreviated).month().day()
        dayFormat.timeZone = calendar.timeZone
        return day(date, format: dayFormat, now: now, calendar: calendar) + " " + date.formatted(time)
    }
}
