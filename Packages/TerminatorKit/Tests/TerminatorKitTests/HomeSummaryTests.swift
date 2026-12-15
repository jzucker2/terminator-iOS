import Foundation
import Testing

@testable import TerminatorKit

@Suite("Home's summary")
struct HomeSummaryTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func date(_ text: String) -> Date {
        var components = DateComponents()
        let parts = text.split(separator: "-").map { Int($0)! }
        (components.year, components.month, components.day, components.hour) = (parts[0], parts[1], parts[2], 12)
        return calendar.date(from: components)!
    }

    @Test func theWeekStartsOnTheUsersDay() {
        // Wednesday, 16 December 2026.
        let monday = HomeSummary.week(containing: date("2026-12-16"), firstWeekday: 2, calendar: calendar)
        #expect(calendar.component(.weekday, from: monday.start) == 2)
        #expect(calendar.component(.day, from: monday.start) == 14)
        #expect(monday.duration == 7 * 24 * 3600)

        let sunday = HomeSummary.week(containing: date("2026-12-16"), firstWeekday: 1, calendar: calendar)
        #expect(calendar.component(.day, from: sunday.start) == 13)

        // A Sunday is the last day of a Monday week, and the first of a Sunday one.
        let lastDay = HomeSummary.week(containing: date("2026-12-20"), firstWeekday: 2, calendar: calendar)
        #expect(calendar.component(.day, from: lastDay.start) == 14)
        let firstDay = HomeSummary.week(containing: date("2026-12-20"), firstWeekday: 1, calendar: calendar)
        #expect(calendar.component(.day, from: firstDay.start) == 20)
    }

    @Test func theNextWeeksFirstMomentIsntThisWeeks() {
        let week = HomeSummary.week(containing: date("2026-12-16"), firstWeekday: 2, calendar: calendar)
        #expect(HomeSummary.isIn(week, start: week.start))
        #expect(HomeSummary.isIn(week, start: week.end.addingTimeInterval(-1)))
        #expect(!HomeSummary.isIn(week, start: week.end))
        #expect(!HomeSummary.isIn(week, start: week.start.addingTimeInterval(-1)))
        #expect(!HomeSummary.isIn(week, start: nil))
    }

    @Test func totalsAddUpPerSportMostTimeFirst() {
        let (week, sports) = HomeSummary.totals(of: [
            .init(sport: "Run", distanceMeters: 8000, movingTimeSeconds: 2580, elevationGainMeters: 40),
            .init(sport: "Run", distanceMeters: 12000, movingTimeSeconds: 3300, elevationGainMeters: nil),
            .init(sport: "Workout", distanceMeters: nil, movingTimeSeconds: 3600, elevationGainMeters: nil),
            .init(sport: nil, distanceMeters: 1000, movingTimeSeconds: nil, elevationGainMeters: nil)
        ])
        #expect(week.count == 4)
        #expect(week.distanceMeters == 21000)
        #expect(week.movingTimeSeconds == 9480)
        #expect(week.elevationGainMeters == 40)
        #expect(sports.map(\.sport) == ["Run", "Workout", ""])
        #expect(sports.first?.count == 2)
        #expect(sports.first?.distanceMeters == 20000)
    }

    @Test func anEmptyWeekHasNoSports() {
        let (week, sports) = HomeSummary.totals(of: [])
        #expect(week == HomeSummary.Totals())
        #expect(sports.isEmpty)
    }

    @Test func stepsTowardTheGoal() {
        #expect(HomeSummary.stepProgress(steps: 5000, goal: 10000) == 0.5)
        #expect(HomeSummary.stepProgress(steps: 15000, goal: 10000) == 1)
        #expect(HomeSummary.stepProgress(steps: nil, goal: 10000) == 0)
        #expect(HomeSummary.stepProgress(steps: 5000, goal: nil) == nil)
        #expect(HomeSummary.stepProgress(steps: 5000, goal: 0) == nil)
    }
}
