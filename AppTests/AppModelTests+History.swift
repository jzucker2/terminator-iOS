import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// What's older than a pull brings (the server's 0.73.0): the activities list going on past
/// the newest 600, and a chart's "All" reading its whole history, both into the cache.
extension AppModelTests {
    private func loggedIn() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
    }

    private func activities() throws -> Int {
        try model.container.mainContext.fetchCount(FetchDescriptor<CachedActivity>())
    }

    /// 600 more, older than the sample's 4: the pull keeps the newest 600.
    private func olderOnes() {
        server.withState { state in
            let template = state.activities[0]
            state.activities += (1...600).map { index in
                var old = template
                old.id = UUID()
                old.startDate = .now - 86400 * Double(10 + index)
                return old
            }
        }
    }

    @Test func olderActivitiesAreReadIntoTheCacheAsTheListGoesOn() async throws {
        olderOnes()
        try await loggedIn()
        #expect(try activities() == 600)
        await model.checkOlderActivities()
        #expect(model.olderActivities == .more)

        await model.loadOlderActivities()
        #expect(try activities() == 604)
        #expect(model.olderActivities == .none)
        await model.loadOlderActivities()  // nothing left: not asked
        #expect(server.requests.filter { $0 == "GET activities" }.count == 4)

        // A full Strava sync brings an older one, and the server answers `reset`: the list,
        // which had reached the end, goes on again to it.
        server.withState { state in
            var imported = state.activities[0]
            imported.id = UUID()
            imported.startDate = .now - 86400 * 2000
            state.activities.append(imported)
        }
        await model.refresh(everything: true)
        #expect(model.olderActivities == .more)
        while model.olderActivities == .more { await model.loadOlderActivities() }
        #expect(model.olderActivities == .none)
        #expect(try activities() == 605)

        // Reset local data: the pull brings the newest 600 again, and the list can go on again.
        await model.resetLocalData()
        #expect(model.olderActivities == .unknown)
        await model.checkOlderActivities()
        #expect(model.olderActivities == .more)
        while model.olderActivities == .more { await model.loadOlderActivities() }
        #expect(try activities() == 605)

        await model.logOut()
        #expect(model.olderActivities == .unknown)
    }

    /// 600 cached go back about 600 days: a filter's dates within them have nothing older to read,
    /// while a sport's or a gear's match could be older still.
    @Test func aFilterReadsOnOnlyWhereAnOlderActivityCouldMatch() async throws {
        olderOnes()
        try await loggedIn()
        await model.checkOlderActivities()
        #expect(model.olderActivities == .more)
        for dates in ActivityFilter.DateRange.allCases where dates != .all {
            #expect(model.olderActivities(for: ActivityFilter(dates: dates)) == .none)
            #expect(model.olderActivities(for: ActivityFilter(sportTypes: ["Swim"], dates: dates)) == .none)
        }
        #expect(model.olderActivities(for: ActivityFilter()) == .more)
        #expect(model.olderActivities(for: ActivityFilter(sportTypes: ["Swim"])) == .more)
        #expect(model.olderActivities(for: ActivityFilter(gearIDs: ["g1"])) == .more)

        // Not known where they start (space just freed): it reads only the pages the dates reach
        // (200 activities to a page, one a day), and brings nothing older back.
        for (dates, pages) in [(ActivityFilter.DateRange.last4Weeks, 1), (.last12Months, 2)] {
            try await model.freeUpSpace()
            let filter = ActivityFilter(sportTypes: ["Swim"], dates: dates)
            #expect(model.olderActivities(for: filter) == .unknown)
            let before = server.requests.count { $0 == "GET activities" }
            while model.olderActivities(for: filter) != .none { await model.loadOlderActivities(for: filter) }
            #expect(server.requests.count { $0 == "GET activities" } - before == pages)
            #expect(try activities() == 600)
        }
        // All time goes on from there to the end.
        while model.olderActivities(for: ActivityFilter()) != .none { await model.loadOlderActivities() }
        #expect(try activities() == 604)
    }

    /// A page the syncs' stop cut off (for a log out, reset or start over) isn't tried again until
    /// the cache is wiped: tried at once, it would be refused over and over while they stop, and
    /// could then write into the cache about to go.
    @Test func aPageCutOffByStoppingTheSyncsWaitsForTheWipe() async throws {
        olderOnes()
        try await loggedIn()
        server.gate.hold("GET activities")
        let load = Task { await model.loadOlderActivities() }
        await server.gate.arrival(of: "GET activities")
        let asked = server.requests.filter { $0 == "GET activities" }.count
        await model.engine?.cancelSyncs()
        await load.value
        #expect(model.olderActivities == .loading)
        server.gate.release("GET activities")
        await model.loadOlderActivities()  // the row, still showing loading: not asked again
        #expect(server.requests.filter { $0 == "GET activities" }.count == asked)

        await model.resetLocalData()
        #expect(model.olderActivities == .unknown)
    }

    @Test func offlineTheListSaysOlderOnesComeOnline() async throws {
        olderOnes()
        try await loggedIn()
        server.isOffline = true
        await model.loadOlderActivities()
        #expect(model.olderActivities == .failed("Older activities show once you're online."))
        server.isOffline = false
        await model.loadOlderActivities()  // the row's Try again
        #expect(model.olderActivities == .none)
        #expect(try activities() == 604)
    }

    @Test func aChartsAllReadsItsWholeHistoryOrSaysItCant() async throws {
        try await loggedIn()
        let old = server.withState { state in
            var old = state.measurements[0]  // the sample's weight
            old.id = UUID()
            old.measuredAt = .now - 86400 * 2000
            state.measurements.append(old)
            return old
        }
        await model.readHistory(of: .weight)
        #expect(model.historyReads["weight"] == .done)
        let weights = try model.container.mainContext.fetch(FetchDescriptor<CachedMeasurement>()).filter { $0.kind == "weight" }
        #expect(weights.contains { $0.remoteID == old.id })

        server.isOffline = true
        await model.readHistory(of: nil)
        #expect(model.historyReads["days"] == .failed("The rest shows once you're online: this is what the phone keeps."))
    }
}
