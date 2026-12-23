import Foundation
import Testing
@testable import TerminatorKit

/// Weeks, months and years without a workout, which the server leaves out.
@Suite("Workout totals' empty periods")
struct WorkoutTotalsGapTests {
    func filled(
        _ period: ActivityTotalsDTO.Period, _ starts: [String], weekStart: String = "monday", zone: String = "UTC"
    ) throws -> [String] {
        let buckets = try starts.map { WorkoutTotalsDTO.Bucket(start: try #require(DayKey(rawValue: $0)), sums: .init(sets: 1)) }
        let totals = WorkoutTotalsDTO(period: period, weekStart: weekStart, buckets: buckets, total: .init(), muscles: [], exercises: [])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let every = totals.everyBucket(calendar)
        #expect(every.filter { $0.sums.sets == 1 }.map(\.start.rawValue) == starts)  // each as it was
        return every.map(\.start.rawValue)
    }

    @Test func theOnesBetweenAreThere() throws {
        #expect(try filled(.month, ["2025-11-01", "2026-02-01"]) == ["2025-11-01", "2025-12-01", "2026-01-01", "2026-02-01"])
        #expect(try filled(.year, ["2023-01-01", "2025-01-01"]) == ["2023-01-01", "2024-01-01", "2025-01-01"])
        #expect(try filled(.week, ["2026-12-07", "2026-12-28"]) == ["2026-12-07", "2026-12-14", "2026-12-21", "2026-12-28"])
        #expect(try filled(.week, ["2026-12-06", "2026-12-20"], weekStart: "sunday") == ["2026-12-06", "2026-12-13", "2026-12-20"])
    }

    @Test(arguments: ["America/Los_Angeles", "Europe/Berlin", "Pacific/Auckland"]) func acrossAClockChange(zone: String) throws {
        let weeks = try filled(.week, ["2026-03-02", "2026-04-13"], zone: zone)
        #expect(weeks == ["2026-03-02", "2026-03-09", "2026-03-16", "2026-03-23", "2026-03-30", "2026-04-06", "2026-04-13"])
    }

    @Test func noneToFill() throws {
        #expect(try filled(.month, []).isEmpty)
        #expect(try filled(.month, ["2026-01-01"]) == ["2026-01-01"])
        #expect(try filled(.month, ["2026-01-01", "2026-02-01"]) == ["2026-01-01", "2026-02-01"])
    }

    /// A day typed as the year 1: it stops, and keeps what was sent.
    @Test func aDayFarTooOldDoesntMakeThemWithoutEnd() throws {
        #expect(try filled(.week, ["0001-01-01", "2026-12-21"]).count <= 5201)
    }
}
