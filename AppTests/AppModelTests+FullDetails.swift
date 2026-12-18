import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// An activity's "Get its full details from Strava" (the server's 0.68.0): online, on a tap.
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
