import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Records (the server's 0.77.0): read from the server, kept for offline, and each effort's run
/// opened on Activities.
extension AppModelTests {
    /// Logged in, with the fake server's runs' full details fetched, so they have best efforts.
    private func loggedInWithBestEfforts() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.fetchEveryRunsDetails()
    }

    private func kept() throws -> [String: ActivityRecordsDTO] {
        let rows = try model.container.mainContext.fetch(FetchDescriptor<CachedRecords>())
        return Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.records.map { (row.period, $0) } })
    }

    @Test func recordsAreReadAndKeptForEachPeriod() async throws {
        try await loggedInWithBestEfforts()
        try await model.loadRecords(.allTime)
        let thisYear = Calendar.current.component(.year, from: .now)
        try await model.loadRecords(.year(thisYear))
        let all = try #require(try kept()["all"])
        #expect(!all.distances.isEmpty)
        #expect(all.distances.allSatisfy { !$0.efforts.isEmpty })
        #expect(try kept()[String(thisYear)] != nil)
        #expect(server.requests.filter { $0 == "GET activities/records" }.count == 2)
    }

    /// Offline the read fails, and what the server said last stays for Records to show.
    @Test func offlineTheLastAnswerStays() async throws {
        try await loggedInWithBestEfforts()
        try await model.loadRecords(.allTime)
        server.isOffline = true
        await #expect(throws: (any Error).self) { try await model.loadRecords(.allTime) }
        #expect(try kept()["all"] != nil)
    }

    @Test func loggingOutForgetsThemAndClosesRecords() async throws {
        try await loggedInWithBestEfforts()
        try await model.loadRecords(.allTime)
        model.showsRecords = true
        await model.logOut()
        #expect(try kept().isEmpty)
        #expect(!model.showsRecords)
    }

    /// A record's run opens on Activities, with Records (a sheet over every tab) closed; one older
    /// than the cache is read from the server first.
    @Test func aRecordsRunOpensOnActivities() async throws {
        try await loggedInWithBestEfforts()
        model.showsRecords = true
        let cached = server.withState { $0.activities[0].id }
        await model.openFromRecords(cached)
        #expect(!model.showsRecords && model.selectedTab == .activities && model.selectedActivityID == cached)

        let older = server.addRun(name: "Long ago", daysAgo: 3 * 365, details: true)
        model.showsRecords = true
        await model.openFromRecords(older)
        #expect(!model.showsRecords && model.selectedActivityID == older)
        #expect(server.requests.contains("GET activities/\(older.uuidString.lowercased())"))
        let stored = try model.container.mainContext.fetch(FetchDescriptor<CachedActivity>()).map(\.remoteID)
        #expect(stored.contains(older))  // kept, so it opens as a cached one does
    }

    /// A server older than 0.77.0 answers 404: Records says it needs a newer one.
    @Test func aServerWithoutRecordsSaysItNeedsANewerOne() async throws {
        try await loggedInWithBestEfforts()
        server.withState { $0.hasRecords = false }
        await #expect(throws: RecordsError.serverTooOld) { try await model.loadRecords(.allTime) }
    }

    @Test func runsWithoutDetailsAreListedFromTheServer() async throws {
        try await loggedInWithBestEfforts()
        let run = server.addRun(name: "Long ago", daysAgo: 3 * 365)
        let page = try await model.runsWithoutDetails()
        #expect(page.items.map(\.id) == [run])
        #expect(page.items.allSatisfy { $0.sportType == "Run" })
    }

    @Test func aRecordsLinkOpensRecords() async throws {
        try await loggedInWithBestEfforts()
        var components = URLComponents(string: "terminator://open")!
        components.queryItems = [.init(name: "v", value: "1"), .init(name: "server", value: "http://localhost:8847"),
                                 .init(name: "page", value: "records")]
        await model.open(components.url!)
        #expect(model.showsRecords)
    }

    /// Records' words for the runs without full details.
    @Test func theRunsWithoutDetailsAreCounted() {
        #expect(RecordsView.missingSummary(1, period: .allTime) == "1 run has no full details yet, so its best efforts may be missing.")
        #expect(RecordsView.missingSummary(12, period: .year(2026))
            == "12 runs in 2026 have no full details yet, so their best efforts may be missing.")
    }
}

/// How an activity's splits show their climb.
struct ActivityDetailsSectionsTests {
    @Test func aClimbIsSignedByTheWholeNumberShown() {
        #expect(ActivityDetailsSections.signed(ActivityDetailsSections.elevation(12.4, units: .metric)) == "+12")
        #expect(ActivityDetailsSections.signed(ActivityDetailsSections.elevation(0.3, units: .metric)) == "0")
        #expect(ActivityDetailsSections.signed(ActivityDetailsSections.elevation(-0.3, units: .metric)) == "0")
        #expect(ActivityDetailsSections.signed(ActivityDetailsSections.elevation(-4.2, units: .metric)) == "−4")
        #expect(ActivityDetailsSections.signed(ActivityDetailsSections.elevation(3.048, units: .imperial)) == "+10")
    }
}
