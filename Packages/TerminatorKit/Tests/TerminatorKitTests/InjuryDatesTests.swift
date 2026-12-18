import Foundation
import Testing
@testable import TerminatorKit

@Suite("Injury dates: a year when it isn't this one, and how far in")
struct InjuryDatesTests {
    // A fixed calendar and locale, so the words don't depend on the Mac's.
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()
    /// Midday, Wednesday Jan 6, 2027: just after a new year.
    var now: Date { DayKey(rawValue: "2027-01-06")!.date(calendar: calendar)!.addingTimeInterval(12 * 3600) }

    private func day(_ raw: String) -> DayKey { DayKey(rawValue: raw)! }

    @Test func aCheckInsDayHasAYearOnlyFromAnotherYear() {
        #expect(InjuryDates.day(day("2027-01-06"), now: now, calendar: calendar) == "Today")
        #expect(InjuryDates.day(day("2027-01-05"), now: now, calendar: calendar) == "Yesterday")
        #expect(InjuryDates.day(day("2027-01-04"), now: now, calendar: calendar) == "Mon, Jan 4")
        // Last year's, even only a week ago, says so.
        #expect(InjuryDates.day(day("2026-12-30"), now: now, calendar: calendar) == "Wed, Dec 30, 2026")
    }

    /// On the Japanese calendar a year's number starts again with each era: 1997 was Heisei 9 and
    /// 2027 is Reiwa 9, so a check-in from 1997 isn't "this year".
    @Test func anotherErasYearWithTheSameNumberIsntThisYear() {
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = calendar.timeZone
        japanese.locale = calendar.locale
        #expect(InjuryDates.day(day("2027-01-04"), now: now, calendar: japanese) == "Mon, Jan 4")
        #expect(InjuryDates.day(day("1997-03-01"), now: now, calendar: japanese) != "Sat, Mar 1")
    }

    @Test func aCheckInSaysWhichDayOfTheInjuryItWas() {
        let start = day("2026-12-28")
        #expect(InjuryDates.dayOfInjury(start, startedOn: start, calendar: calendar) == 1)
        #expect(InjuryDates.dayOfInjury(day("2027-01-02"), startedOn: start, calendar: calendar) == 6)
        #expect(InjuryDates.dayOfInjury(day("2026-12-27"), startedOn: start, calendar: calendar) == nil)
    }

    @Test func aCurrentInjurySaysSinceWhenAndWhichDayItsOn() {
        #expect(InjuryDates.span(start: day("2027-01-06"), end: nil, now: now, calendar: calendar) == "Since today · day 1")
        #expect(InjuryDates.span(start: day("2027-01-05"), end: nil, now: now, calendar: calendar) == "Since yesterday · day 2")
        #expect(InjuryDates.span(start: day("2027-01-01"), end: nil, now: now, calendar: calendar) == "Since Jan 1 · day 6")
        #expect(InjuryDates.span(start: day("2026-12-20"), end: nil, now: now, calendar: calendar) == "Since Dec 20, 2026 · day 18")
    }

    @Test func aPastInjurySaysHowLongItLastedWithYearsWhereNeeded() {
        #expect(InjuryDates.span(start: day("2027-01-01"), end: day("2027-01-04"), now: now, calendar: calendar)
            == "Jan 1 – Jan 4 · 4 days")
        // Over the new year: both years.
        #expect(InjuryDates.span(start: day("2026-12-20"), end: day("2027-01-02"), now: now, calendar: calendar)
            == "Dec 20, 2026 – Jan 2, 2027 · 2 weeks")
        // All last year: the year once, at the end.
        #expect(InjuryDates.span(start: day("2026-03-01"), end: day("2026-06-15"), now: now, calendar: calendar)
            == "Mar 1 – Jun 15, 2026 · 3 months")
    }

    @Test func lengthsRoundToWeeksThenMonths() {
        #expect(InjuryDates.length(days: 1) == "1 day")
        #expect(InjuryDates.length(days: 13) == "13 days")
        #expect(InjuryDates.length(days: 14) == "2 weeks")
        #expect(InjuryDates.length(days: 62) == "8 weeks")
        #expect(InjuryDates.length(days: 63) == "2 months")
    }
}
