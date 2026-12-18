import Foundation

/// How an injury's days read. A year only when it isn't this one (as Messages and Mail write
/// them), so last year's check-ins don't read as this year's; "Today" and "Yesterday" for the
/// last two; and how far into the injury each check-in was. Days count from the start, the
/// start being day 1.
public enum InjuryDates {
    /// A check-in's day: "Today", "Yesterday", "Mon, Dec 14", or "Mon, Dec 14, 2025" in another year.
    public static func day(_ day: DayKey, now: Date = .now, calendar: Calendar = .current) -> String {
        relative(day, now: now, calendar: calendar)
            ?? format(day, weekday: true, year: !isThisYear(day, now: now, calendar: calendar), calendar: calendar)
    }

    /// Which day of the injury `day` is, from 1 on its first; nil before it started.
    public static func dayOfInjury(_ day: DayKey, startedOn start: DayKey, calendar: Calendar = .current) -> Int? {
        guard let days = daysBetween(start, day, calendar: calendar), days >= 0 else { return nil }
        return days + 1
    }

    /// An injury's span: "Since Dec 10 · day 7" while it's current ("Since today · day 1"), or
    /// "Dec 1 – Dec 20 · 20 days" once it's over, with years as ``day(_:now:calendar:)`` gives them.
    public static func span(start: DayKey, end: DayKey?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let end else {
            let since = relative(start, now: now, calendar: calendar)?.lowercased()
                ?? format(start, weekday: false, year: !isThisYear(start, now: now, calendar: calendar), calendar: calendar)
            let today = DayKey(date: now, calendar: calendar)
            let day = dayOfInjury(today, startedOn: start, calendar: calendar).map { " · day \($0)" } ?? ""
            return "Since \(since)\(day)"
        }
        // Both years when it crossed one; one at the end when it was all in another year.
        let crossed = year(start, calendar) != year(end, calendar)
        let other = !isThisYear(end, now: now, calendar: calendar)
        let from = format(start, weekday: false, year: crossed, calendar: calendar)
        let to = format(end, weekday: false, year: crossed || other, calendar: calendar)
        let lasted = dayOfInjury(end, startedOn: start, calendar: calendar).map { " · " + length(days: $0) } ?? ""
        return "\(from) – \(to)\(lasted)"
    }

    /// How long, roughly: "1 day", "12 days", "3 weeks", "4 months".
    public static func length(days: Int) -> String {
        switch days {
        case ..<14: days == 1 ? "1 day" : "\(days) days"
        case ..<63: "\(days / 7) weeks"
        default: "\(Int(Double(days) / 30.44)) months"
        }
    }

    private static func relative(_ day: DayKey, now: Date, calendar: Calendar) -> String? {
        switch daysBetween(day, DayKey(date: now, calendar: calendar), calendar: calendar) {
        case 0: "Today"
        case 1: "Yesterday"
        default: nil
        }
    }

    private static func format(_ day: DayKey, weekday: Bool, year: Bool, calendar: Calendar) -> String {
        guard let date = day.date(calendar: calendar) else { return day.rawValue }
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if weekday { style = style.weekday(.abbreviated) }
        if year { style = style.year() }
        return date.formatted(style.locale(calendar.locale ?? .autoupdatingCurrent))
    }

    private static func isThisYear(_ day: DayKey, now: Date, calendar: Calendar) -> Bool {
        year(day, calendar) == year(of: now, calendar)
    }

    /// Its year in `calendar`, with its era: a Japanese year's number starts again with each era.
    private static func year(_ day: DayKey, _ calendar: Calendar) -> [Int]? {
        day.date(calendar: calendar).map { year(of: $0, calendar) }
    }

    private static func year(of date: Date, _ calendar: Calendar) -> [Int] {
        let parts = calendar.dateComponents([.era, .year], from: date)
        return [parts.era ?? 0, parts.year ?? 0]
    }

    private static func daysBetween(_ from: DayKey, _ to: DayKey, calendar: Calendar) -> Int? {
        guard let start = from.date(calendar: calendar), let end = to.date(calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: start, to: end).day
    }
}
