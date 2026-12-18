import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Sync's "Get everything from Strava again" (0.26.0): the server's full sync, followed
/// to its end while Settings is open.
extension AppModelTests {
    private func loggedIn() async throws {
        model.stravaSyncPollInterval = .milliseconds(1)
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
    }

    @Test func aFullStravaSyncIsFollowedToTheEndAndThenPulled() async throws {
        try await loggedIn()
        await model.startFullStravaSync()
        let started = try #require(model.stravaSync)
        #expect(started.progress == .waiting && started.isUnderWay)
        #expect(server.withState { $0.stravaSyncs.map(\.full) } == [true])

        let before = server.requests.count
        await model.followStravaSync()
        #expect(model.stravaSync?.progress == .finished)
        #expect(model.stravaSync?.isUnderWay == false)
        // Finished, so what it brought is pulled.
        #expect(server.requests.dropFirst(before).contains { $0.hasPrefix("GET changes") || $0.hasPrefix("GET activities") })
    }

    @Test func oneAlreadyUnderWayIsFollowedNotQueuedAgain() async throws {
        try await loggedIn()
        await model.startFullStravaSync()
        await model.startFullStravaSync()  // the button waits, but a second tap is harmless
        #expect(server.withState { $0.stravaSyncs.count } == 1)
        model.stravaSync = nil  // as if the app had been closed while it ran
        await model.startFullStravaSync()
        #expect(server.withState { $0.stravaSyncs.count } == 1)  // the server answered with the same job
        #expect(model.stravaSync?.jobID == "strava-sync-1")
    }

    @Test func aFailedSyncOrNoStravaSaysSo() async throws {
        try await loggedIn()
        server.withState { $0.stravaSyncFails = true }
        await model.startFullStravaSync()
        await model.followStravaSync()
        #expect(model.stravaSync?.progress == .failed)
        #expect(model.stravaSync?.text == "It didn't finish. Try again later.")

        server.withState { $0.stravaLinked = false }
        await model.startFullStravaSync()
        #expect(model.stravaSync?.text == "No Strava account is linked. Link one in the server's web app, under Settings.")
        #expect(model.stravaSync?.isUnderWay == false)
    }

    @Test func aJobTheServerLetGoOfIsTakenAsOver() async throws {
        try await loggedIn()
        await model.startFullStravaSync()
        server.withState { $0.jobs = [:] }
        await model.followStravaSync()
        #expect(model.stravaSync?.progress == .gone)
    }
}
