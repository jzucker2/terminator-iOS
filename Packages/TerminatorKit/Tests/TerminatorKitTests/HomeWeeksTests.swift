import Foundation
import Testing

@testable import TerminatorKit

/// Home's last weeks: this week against last, and the main sports' charts over 8 weeks.
@Suite("Home's last weeks")
struct HomeWeeksTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt  // a summer time change in March
        return calendar
    }()

    func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    var thisWeek: DateInterval {
        HomeSummary.week(containing: day(2027, 4, 7), firstWeekday: 2, calendar: calendar)  // Monday 5 April
    }

    func run(_ start: Date, km: Double, minutes: Int, sport: String = "Run") -> (start: Date?, amounts: HomeSummary.Amounts) {
        (start, .init(sport: sport, distanceMeters: km * 1000, movingTimeSeconds: minutes * 60, elevationGainMeters: nil))
    }

    func yoga(_ start: Date, minutes: Int) -> (start: Date?, amounts: HomeSummary.Amounts) {
        (start, .init(sport: "Yoga", distanceMeters: nil, movingTimeSeconds: minutes * 60, elevationGainMeters: nil))
    }

    @Test func eightWeeksEndingWithThisOneOnTheSameWeekday() {
        let weeks = HomeSummary.weeks(endingWith: thisWeek, calendar: calendar)
        #expect(weeks.count == 8)
        #expect(weeks.last == thisWeek)
        #expect(weeks.first?.start == day(2027, 2, 15, hour: 0))  // across the clocks going forward
        for (earlier, later) in zip(weeks, weeks.dropFirst()) {
            #expect(earlier.end == later.start)
            #expect(calendar.component(.weekday, from: later.start) == 2)
        }
    }

    @Test func aWeeksTotalsHoldOnlyItsActivities() {
        let weeks = HomeSummary.weeks(endingWith: thisWeek, count: 2, calendar: calendar)
        let totals = HomeSummary.totals(of: [
            run(day(2027, 4, 6), km: 8, minutes: 45),
            run(day(2027, 4, 5, hour: 0), km: 5, minutes: 30, sport: "TrailRun"),  // this week's first moment
            run(day(2027, 4, 4, hour: 23), km: 10, minutes: 60),  // last week's last hour
            (nil, .init(sport: "Run", distanceMeters: 1, movingTimeSeconds: 1, elevationGainMeters: nil))
        ], in: weeks)
        #expect(totals.map(\.total.count) == [1, 2])
        #expect(totals.last?.sport("Running")?.distanceMeters == 13000)
        #expect(totals.first?.sport("Yoga") == nil)
    }

    @Test func aSportComparesItsDistanceWithLastWeeks() {
        var this = HomeSummary.Totals(sport: "Running")
        this.count = 2
        this.distanceMeters = 15000
        var before = this
        before.distanceMeters = 8000
        #expect(HomeSummary.versus(this, before: before, units: .metric) == "▲ 7.00 km vs last week")
        #expect(HomeSummary.versus(before, before: this, units: .metric) == "▼ 7.00 km vs last week")
        #expect(HomeSummary.versus(this, before: this, units: .metric) == "Same as last week")
        before.distanceMeters = 14999  // shows as 15.00 km either way
        #expect(HomeSummary.versus(this, before: before, units: .metric) == "Same as last week")
        #expect(HomeSummary.versus(this, before: nil, units: .metric) == "None last week")
        // Nothing this week but some last week: all of it down.
        #expect(HomeSummary.versus(nil, before: this, units: .imperial) == "▼ 9.32 mi vs last week")
    }

    @Test func aSportWithoutDistanceComparesItsTime() {
        var this = HomeSummary.Totals(sport: "Yoga")
        this.count = 1
        this.movingTimeSeconds = 1800
        var before = this
        before.movingTimeSeconds = 3600
        #expect(HomeSummary.versus(this, before: before, units: .metric) == "▼ 30:00 vs last week")
    }

    @Test func theChartsAreTheSportsWithTheMostActivities() {
        let weeks = HomeSummary.weeks(endingWith: thisWeek, count: 3, calendar: calendar)
        let totals = HomeSummary.totals(of: [
            run(day(2027, 4, 6), km: 8, minutes: 45),
            run(day(2027, 3, 23), km: 10, minutes: 60, sport: "TrailRun"),
            run(day(2027, 3, 24), km: 5, minutes: 30),
            yoga(day(2027, 4, 7), minutes: 30),
            yoga(day(2027, 3, 30), minutes: 45),
            run(day(2027, 3, 31), km: 20, minutes: 60, sport: "Ride"),
            run(day(2027, 3, 31), km: 0, minutes: 50, sport: "Workout")
        ], in: weeks)
        let trends = HomeSummary.trends(totals)
        // Running 3, Yoga 2, then Ride and Workout with one each, by name.
        #expect(trends.map(\.sport) == ["Running", "Yoga", "Ride"])
        #expect(trends[0].measure == .distance)
        #expect(trends[0].values == [15000, 0, 8000])
        #expect(trends[1].measure == .time)
        #expect(trends[1].values == [0, 2700, 1800])
    }

    @Test func noActivitiesNoCharts() {
        let weeks = HomeSummary.weeks(endingWith: thisWeek, calendar: calendar)
        #expect(HomeSummary.trends(HomeSummary.totals(of: [], in: weeks)).isEmpty)
    }
}
