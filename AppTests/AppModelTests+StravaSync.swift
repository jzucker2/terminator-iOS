import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Sync's "Get everything from Strava again" (built in 0.26.0, shown to admins once
/// the server says who they are): the server's full sync, followed to its end while the app is open.
extension AppModelTests {
    private func loggedIn() async throws {
        server.withState { $0.user.isSuperuser = true }
        model.stravaSyncPollInterval = .milliseconds(1)
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
    }

    /// Waits for the model to finish following the job.
    private func followed() async {
        await model.stravaSyncFollower?.value
    }

    /// Followed by the model, not by Settings, so it pulls whatever screen is open.
    @Test func aFullStravaSyncIsFollowedToTheEndAndThenPulled() async throws {
        try await loggedIn()
        let before = server.requests.count
        await model.startFullStravaSync()
        let started = try #require(model.stravaSync)
        #expect(started.progress == .waiting && started.isUnderWay && !started.joined)
        #expect(started.text == "Waiting its turn on the server.")
        #expect(server.withState { $0.stravaSyncs.map(\.full) } == [true])

        await followed()
        #expect(model.stravaSync?.progress == .finished)
        #expect(model.stravaSync?.isUnderWay == false)
        #expect(model.stravaSync?.text == "Done: every activity is as Strava has it.")
        // Finished, so what it brought is pulled.
        #expect(server.requests.dropFirst(before).contains { $0.hasPrefix("GET changes") || $0.hasPrefix("GET activities") })
    }

    /// The server answers with a sync already queued or running, full or not, and doesn't say
    /// which: it isn't said to be getting everything.
    @Test func oneAlreadyUnderWayIsFollowedNotQueuedAgain() async throws {
        try await loggedIn()
        model.stravaSyncPollInterval = .seconds(60)  // so the job stays queued while this runs
        await model.startFullStravaSync()
        await model.startFullStravaSync()  // the button waits, but a second tap is harmless
        #expect(server.withState { $0.stravaSyncs.count } == 1)
        #expect(model.stravaSync?.joined == false)
        model.stravaSync = nil  // as if the app had been closed while it ran
        await model.startFullStravaSync()
        #expect(server.withState { $0.stravaSyncs.count } == 1)  // the server answered with the same job
        #expect(model.stravaSync?.jobID == "strava-sync-1")
        #expect(model.stravaSync?.joined == true)
        #expect(model.stravaSync?.text?.hasPrefix("A sync was already under way on the server") == true)
        model.stravaSyncFollower?.cancel()
    }

    /// Shown to the server's admins only, as it says in `GET /users/me`; anyone else asking
    /// anyway is told it's theirs.
    @Test func itsForTheServersAdminsOnly() async throws {
        server.withState { $0.user.isSuperuser = false }
        model.stravaSyncPollInterval = .milliseconds(1)
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let profile = try ModelContext(model.container).fetch(FetchDescriptor<CachedProfile>()).first
        #expect(!AppModel.mayStartFullStravaSync(profile))
        await model.startFullStravaSync()
        #expect(model.stravaSync?.text == "Only the server's admins can get everything from Strava again.")
        #expect(server.withState { $0.stravaSyncs }.isEmpty)
        server.withState { $0.user.isSuperuser = true }
        await model.refresh(everything: true)
        let pulled = try ModelContext(model.container).fetch(FetchDescriptor<CachedProfile>()).first
        #expect(AppModel.mayStartFullStravaSync(pulled))
    }

    @Test func aFailedSyncOrNoStravaSaysSo() async throws {
        try await loggedIn()
        server.withState { $0.stravaSyncFails = true }
        await model.startFullStravaSync()
        await followed()
        #expect(model.stravaSync?.progress == .failed)
        #expect(model.stravaSync?.text == "It didn't finish. Try again later.")

        server.withState { $0.stravaLinked = false }
        await model.startFullStravaSync()
        #expect(model.stravaSync?.text == "No Strava account is linked. Link one in the server's web app, under Settings.")
        #expect(model.stravaSync?.isUnderWay == false)
    }

    @Test func aJobTheServerLetGoOfIsTakenAsOver() async throws {
        try await loggedIn()
        model.stravaSyncPollInterval = .seconds(60)
        await model.startFullStravaSync()
        model.stravaSyncFollower?.cancel()  // followed again below, once the server has let go of it
        await model.stravaSyncFollower?.value
        server.withState { $0.jobs = [:] }
        model.stravaSyncPollInterval = .milliseconds(1)
        await model.followStravaSync()
        #expect(model.stravaSync?.progress == .gone)
    }

    @Test func loggingOutStopsFollowingIt() async throws {
        try await loggedIn()
        model.stravaSyncPollInterval = .seconds(60)
        await model.startFullStravaSync()
        let follower = try #require(model.stravaSyncFollower)
        await model.logOut()
        await follower.value  // ends rather than waiting out its minute
        #expect(model.stravaSync == nil && model.stravaSyncFollower == nil)
    }
}
