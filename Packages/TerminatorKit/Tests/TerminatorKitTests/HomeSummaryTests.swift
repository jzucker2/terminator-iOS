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
        #expect(sports.map(\.sport) == ["Running", "Workout", ""])
        #expect(sports.first?.count == 2)
        #expect(sports.first?.distanceMeters == 20000)
    }

    @Test func runsOfEveryKindCountAsOneRunning() {
        let (week, sports) = HomeSummary.totals(of: [
            .init(sport: "Run", distanceMeters: 8000, movingTimeSeconds: 2580, elevationGainMeters: nil),
            .init(sport: "TrailRun", distanceMeters: 10000, movingTimeSeconds: 4000, elevationGainMeters: 300),
            .init(sport: "VirtualRun", distanceMeters: 5000, movingTimeSeconds: 1500, elevationGainMeters: nil),
            .init(sport: "Ride", distanceMeters: 30000, movingTimeSeconds: 3600, elevationGainMeters: nil)
        ])
        #expect(week.count == 4)
        #expect(sports.map(\.sport) == ["Running", "Ride"])
        #expect(sports.first?.count == 3)
        #expect(sports.first?.distanceMeters == 23000)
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

    @Test func garminDevicesAreNamedOnceEachInOrder() {
        let devices = HomeSummary.garminDevices(["Garmin Forerunner 265", nil, "Garmin Edge 540", "Garmin Forerunner 265", ""])
        #expect(devices == ["Garmin Edge 540", "Garmin Forerunner 265"])
        #expect(HomeSummary.garminDevices([nil, nil]).isEmpty)
    }

    @Test func theRotationShowsFromThePhonesYesterdayNamedFromItsToday() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9)))
        func rotation(from first: String) throws -> RotationStatusDTO {
            let day = try #require(DayKey(rawValue: first)?.date(calendar: calendar))
            let key = { (offset: Double) in DayKey(date: day + offset * 86400 + 3600, calendar: calendar) }
            return RotationStatusDTO(
                yesterday: RotationDayDTO(date: key(0), rotationDay: 1, workouts: ["Leg day"]),
                today: RotationDayDTO(date: key(1), rotationDay: 2, workouts: ["Upper body"]),
                tomorrow: RotationDayDTO(date: key(2), rotationDay: 3, workouts: ["Full body"])
            )
        }
        // Fresh: all three.
        let fresh = HomeSummary.rotationDays(try rotation(from: "2026-12-15"), now: now, calendar: calendar)
        #expect(fresh.map(\.offset) == [-1, 0, 1])
        // Kept from yesterday: its today is now yesterday, its tomorrow today.
        let dayOld = HomeSummary.rotationDays(try rotation(from: "2026-12-14"), now: now, calendar: calendar)
        #expect(dayOld.map(\.offset) == [-1, 0])
        #expect(dayOld.map(\.day.rotationDay) == [2, 3])
        // Older: nothing.
        #expect(HomeSummary.rotationDays(try rotation(from: "2026-12-10"), now: now, calendar: calendar).isEmpty)
    }
}
