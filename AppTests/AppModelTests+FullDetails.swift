import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// An activity's "Get its full details from Strava" (the server's 0.68.0): online, on a tap; and
/// its laps, splits and best efforts, stored with it (0.24.0).
extension AppModelTests {
    private func cached(_ id: UUID) throws -> CachedActivity? {
        try model.container.mainContext.fetch(FetchDescriptor<CachedActivity>()).first { $0.remoteID == id }
    }

    @Test func anActivitysFullDetailsAreStoredOnceFetched() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let run = try #require(server.withState { $0.activities.first })
        #expect(try cached(run.id)?.detailsFetchedAt == nil)
        let others = try model.container.mainContext.fetchCount(FetchDescriptor<CachedActivity>())
        await model.getFullDetails(run.id)
        #expect(try cached(run.id)?.detailsFetchedAt != nil)  // so the button goes
        #expect(try model.container.mainContext.fetchCount(FetchDescriptor<CachedActivity>()) == others)  // the others kept
        #expect(model.fullDetails[run.id] == ActivityRequestState(sending: false, message: nil))
        let stored = try #require(try cached(run.id))
        #expect(stored.details?.laps.isEmpty == false)  // shown offline from now on
        #expect(stored.caloriesKcal != nil && !stored.needsDetails)
    }

    /// "Get them again": an activity changed on Strava since gets the new ones.
    @Test func fullDetailsAreFetchedAgain() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let run = try #require(server.withState { $0.activities.first })
        await model.getFullDetails(run.id)
        let first = try #require(try cached(run.id)?.detailsFetchedAt)
        server.withState { state in
            if let index = state.activities.firstIndex(where: { $0.id == run.id }) {
                state.activities[index].details?.laps.removeLast()  // the user merged two on Strava
                state.activities[index].perceivedExertion = 8
            }
        }
        await model.getFullDetails(run.id)
        let again = try #require(try cached(run.id))
        #expect(try #require(again.detailsFetchedAt) >= first)  // the fake server sends whole seconds
        #expect(again.details?.laps.count == 2 && again.perceivedExertion == 8)
    }

    /// Fetched by the server on its own: a sync says so, without the laps, and the page reads
    /// them from the activity's own endpoint; offline it shows what it has.
    @Test func detailsTheServerFetchedAreReadWhenThePageOpens() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let tempo = try #require(server.withState { $0.activities.first { $0.detailsFetchedAt != nil } })
        let row = try #require(try cached(tempo.id))
        #expect(row.caloriesKcal == tempo.caloriesKcal)  // on every activity
        #expect(row.details == nil && row.needsDetails)
        await model.loadDetails(tempo.id)
        let loaded = try #require(try cached(tempo.id))
        #expect(loaded.details == tempo.details && !loaded.needsDetails)
        #expect(model.loadingDetails.isEmpty)
    }

    /// Asked for again while a read is on its way (newer details on the server, or the page
    /// opened again): read once more when it ends, not dropped.
    @Test func detailsAskedForDuringAReadAreReadAgain() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let tempo = try #require(server.withState { $0.activities.first { $0.detailsFetchedAt != nil } })
        let route = "GET activities/\(tempo.id.uuidString.lowercased())"
        server.gate.hold(route)
        let first = Task { await model.loadDetails(tempo.id) }
        await server.gate.arrival(of: route)
        await model.loadDetails(tempo.id)  // returns at once: the first one reads again
        server.gate.release(route)
        await first.value
        #expect(server.requests.filter { $0 == route }.count == 2)
        #expect(model.loadingDetails.isEmpty && model.detailsAskedAgain.isEmpty)
        #expect(try cached(tempo.id)?.needsDetails == false)
    }

    /// A read still on its way when the login ends doesn't take the next login's page's read.
    @Test func aReadFromAnEarlierLoginDoesntTakeTheNextOnes() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let tempo = try #require(server.withState { $0.activities.first { $0.detailsFetchedAt != nil } })
        let route = "GET activities/\(tempo.id.uuidString.lowercased())"
        server.gate.hold(route)
        let old = Task { await model.loadDetails(tempo.id) }
        await server.gate.arrival(of: route)
        await model.logOut()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        #expect(model.loadingDetails.isEmpty)
        server.gate.release(route)  // the next read isn't held
        await model.loadDetails(tempo.id)  // reads on its own
        await old.value
        #expect(try cached(tempo.id)?.needsDetails == false)
        #expect(model.loadingDetails.isEmpty)
    }

    @Test func withStravasLimitUsedUpTheyreAskedForInTheBackground() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
        let run = try #require(server.withState { $0.activities.first })
        server.withState { $0.stravaRateLimited = true }
        await model.getFullDetails(run.id)
        #expect(server.withState { $0.detailsJobs } == [run.id])
        #expect(model.fullDetails[run.id]?.message
            == "Strava is busy: the server will fetch them in the background, and they'll show after a sync.")
        #expect(try cached(run.id)?.detailsFetchedAt == nil)
        await model.getFullDetails(run.id)
        #expect(server.withState { $0.detailsJobs } == [run.id])  // not queued twice
        #expect(model.fullDetails[run.id]?.message == "Strava is busy: they're already waiting to be fetched in the background.")

        // The job ran on the server: a sync brings them.
        server.withState { state in
            if let index = state.activities.firstIndex(where: { $0.id == run.id }) { state.activities[index].detailsFetchedAt = .now }
        }
        await model.refresh()
        #expect(try cached(run.id)?.detailsFetchedAt != nil)
        await model.logOut()
        #expect(model.fullDetails.isEmpty)
    }
}
