import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Activities' filter and totals: the list narrowed locally, the totals read from the server.
extension AppModelTests {
    @Test func totalsAreReadForTheFilter() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let all = try await model.activityTotals(period: .year, split: .none, filter: ActivityFilter())
        #expect(all.total.count == 4)
        let runs = try await model.activityTotals(period: .month, split: .sport, filter: ActivityFilter(sportTypes: ["Run"]))
        #expect(runs.total.count == 2)
        #expect(Set(runs.buckets.compactMap(\.sportType)) == ["Run"])
        let presets = try await model.activityTotals(period: .year, split: .preset, filter: ActivityFilter())
        #expect(presets.buckets.compactMap(\.preset) == ["Leg day"])
        #expect(server.requests.contains("GET activities/totals"))
    }

    @Test func totalsOfflineSayWhy() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.isOffline = true
        await #expect(throws: (any Error).self) {
            try await model.activityTotals(period: .week, split: .none, filter: ActivityFilter())
        }
    }

    @Test func theFilterOffersTheCachedSportsAndGear() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let context = model.container.mainContext
        let activities = try context.fetch(FetchDescriptor<CachedActivity>())
        let gear = try context.fetch(FetchDescriptor<CachedGear>())
        #expect(ActivityFilterMenu.sports(activities) == ["Run", "WeightTraining", "Yoga"])
        let choices = ActivityFilterMenu.gear(gear, activities: activities).map(\.id)
        // Gear in use (not the retired trainers, which no cached activity wears), then "No gear".
        #expect(Set(choices) == ["g1001", "g1002", "b2001", ActivityFilter.noGear])
        #expect(choices.last == ActivityFilter.noGear)
        #expect(ActivityFilterMenu.sportName(ActivityFilter.noSport) == "No sport")
    }
}

/// The Totals screen's period titles.
@MainActor
struct ActivityTotalsRowsTests {
    @Test func periodsAreTitled() throws {
        let now = try #require(DayKey(rawValue: "2026-12-17")?.date())
        let day = try #require(DayKey(rawValue: "2026-12-14"))
        let thisYear = ActivityTotalsView.periodTitle(day, period: .week, now: now)
        #expect(thisYear.hasPrefix("Week of Dec") && !thisYear.contains("2026"))
        // A week of another year says which, so it can't read like this year's.
        let lastYear = ActivityTotalsView.periodTitle(try #require(DayKey(rawValue: "2025-12-15")), period: .week, now: now)
        #expect(lastYear.hasPrefix("Week of Dec") && lastYear.contains("2025"))
        #expect(ActivityTotalsView.periodTitle(try #require(DayKey(rawValue: "2026-12-01")), period: .month) == "December 2026")
        #expect(ActivityTotalsView.periodTitle(try #require(DayKey(rawValue: "2026-01-01")), period: .year) == "2026")
    }

    /// By preset, the note says the rest are left out; with no filter and no split, there's none.
    @Test func theNoteSaysWhatIsLeftOut() {
        #expect(ActivityTotalsView.note(filtered: false, split: .none) == nil)
        #expect(ActivityTotalsView.note(filtered: false, split: .preset)?.contains("name presets") == true)
        #expect(ActivityTotalsView.note(filtered: true, split: .sport) == "Only what Activities' filter shows.")
        // Empty by preset with the filter on: the filter may be what hides them, so it says so.
        #expect(ActivityTotalsView.emptyMessage(filtered: true, split: .preset).contains("filter"))
        #expect(ActivityTotalsView.emptyMessage(filtered: false, split: .preset) == "No activities named with one of your name presets.")
    }
}
