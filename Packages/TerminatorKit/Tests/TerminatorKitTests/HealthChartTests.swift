import Foundation
import Testing
@testable import TerminatorKit

@Suite struct HealthChartTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Each range starts at the start of the day a month, three months or a year back; All has
    /// no start.
    @Test func rangesStartAtTheStartOfTheirFirstDay() {
        let now = date(2026, 12, 17, hour: 20)
        #expect(ChartRange.month.start(now: now, calendar: calendar) == date(2026, 11, 17, hour: 0))
        #expect(ChartRange.threeMonths.start(now: now, calendar: calendar) == date(2026, 9, 17, hour: 0))
        #expect(ChartRange.year.start(now: now, calendar: calendar) == date(2025, 12, 17, hour: 0))
        #expect(ChartRange.all.start(now: now, calendar: calendar) == nil)
    }

    /// A kind's measurements in the range, oldest first, in the user's units.
    @Test func measurementsAreInTheRangeOldestFirstInTheUsersUnits() {
        let now = date(2026, 12, 17)
        let weights: [(date: Date, storedValue: Double)] = [
            (date(2026, 12, 10), 80),
            (date(2026, 10, 1), 90),  // more than a month back
            (date(2026, 11, 20), 82),
        ]
        let metric = HealthChart.points(weights, kind: .weight, system: .metric, range: .month, now: now, calendar: calendar)
        #expect(metric.map(\.value) == [82, 80])
        #expect(metric.map(\.date) == [date(2026, 11, 20), date(2026, 12, 10)])

        let imperial = HealthChart.points(weights, kind: .weight, system: .imperial, range: .all, now: now, calendar: calendar)
        #expect(imperial.map { ($0.value * 10).rounded() / 10 } == [198.4, 180.8, 176.4])

        let bodyFat = HealthChart.points([(now, 0.182)], kind: .bodyFat, system: .metric, range: .all, now: now, calendar: calendar)
        #expect(bodyFat.map { ($0.value * 10).rounded() / 10 } == [18.2])
    }

    /// Each day in the range that has the total, oldest first, in the user's units.
    @Test func daysInTheRangeWithTheTotal() {
        let now = date(2026, 12, 17)
        let days = [
            DayTotals(date: date(2026, 12, 16, hour: 0), steps: 9000, distanceMeters: 6437.376),
            DayTotals(date: date(2026, 12, 15, hour: 0), steps: nil, distanceMeters: 1000),
            DayTotals(date: date(2026, 12, 14, hour: 0), steps: 12000),
            DayTotals(date: date(2026, 11, 1, hour: 0), steps: 3000),  // more than a month back
        ]
        let steps = HealthChart.points(days, kind: .steps, system: .metric, range: .month, now: now, calendar: calendar)
        #expect(steps.map(\.value) == [12000, 9000])
        let miles = HealthChart.points(days, kind: .distance, system: .imperial, range: .month, now: now, calendar: calendar)
        #expect(miles.map { ($0.value * 100).rounded() / 100 } == [0.62, 4])
        let kilometres = HealthChart.points(days, kind: .distance, system: .metric, range: .all, now: now, calendar: calendar)
        #expect(kilometres.map { ($0.value * 1000).rounded() / 1000 } == [1, 6.437])
    }

    /// Two measurements at the same time are both points, each with its own id.
    @Test func measurementsAtTheSameTimeAreBothPoints() {
        let now = date(2026, 12, 17)
        let points = HealthChart.points([(now, 80), (now, 81)], kind: .weight, system: .metric, range: .all, now: now, calendar: calendar)
        #expect(points.count == 2)
        #expect(Set(points.map(\.id)).count == 2)
    }

    /// A day's key is a Gregorian date, read at its midnight in the phone's time zone, whatever
    /// calendar the phone uses.
    @Test func aDayIsReadAsGregorianInTheTimeZone() {
        let newYork = TimeZone(identifier: "America/New_York")!
        #expect(HealthChart.midnight(ofDay: "2026-12-17", timeZone: newYork) == date(2026, 12, 17, hour: 0))
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        #expect(HealthChart.midnight(ofDay: "2026-12-17", timeZone: tokyo)?.timeIntervalSince1970 == 1_797_433_200)
        #expect(HealthChart.midnight(ofDay: "not a day", timeZone: tokyo) == nil)
    }

    /// A change too small to show at one decimal is no change.
    @Test func aChangeTooSmallToShowIsNone() {
        #expect(HealthChart.isNoChange(0.04))
        #expect(HealthChart.isNoChange(-0.04))
        #expect(!HealthChart.isNoChange(0.06))
        #expect(!HealthChart.isNoChange(-1.2))
    }

    /// The summary under a chart: the change, the average, and the days that met the goal.
    @Test func summaries() {
        let points = [8000, 10000, 12500].enumerated().map { ChartPoint(date: date(2026, 12, 1 + $0), value: Double($1)) }
        #expect(HealthChart.change(points) == 4500)
        #expect(HealthChart.change(Array(points.prefix(1))) == nil)
        #expect(HealthChart.average(points) == 10166.666666666666)
        #expect(HealthChart.average([]) == nil)
        #expect(HealthChart.daysMeeting(10000, in: points) == 2)
    }

    /// A chart's values are written in the user's units.
    @Test func valuesAreWrittenInTheUsersUnits() {
        let english = Locale(identifier: "en_US")
        #expect(DailyChartKind.steps.formatted(8412.4, system: .metric, locale: english) == "8,412 steps")
        #expect(DailyChartKind.distance.formatted(6.21, system: .metric, locale: english) == "6.2 km")
        #expect(DailyChartKind.distance.formatted(3.86, system: .imperial, locale: english) == "3.9 mi")
        #expect(DailyChartKind.activeEnergy.formatted(410.4, system: .metric, locale: english) == "410 kcal")
        #expect(HealthMeasurementKind.weight.formatted(displayValue: 180.84, system: .imperial, locale: english) == "180.8 lb")
        #expect(HealthMeasurementKind.bmi.formatted(displayValue: 24.31, system: .metric, locale: english) == "24.3")
    }
}
