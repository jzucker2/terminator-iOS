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
        #expect(started.progress == .waiting && started.isUnderWay && started.full == true)
        #expect(started.text == "Waiting its turn on the server.")
        #expect(server.withState { $0.stravaSyncs.map(\.full) } == [true])

        await followed()
        #expect(model.stravaSync?.progress == .finished)
        #expect(model.stravaSync?.isUnderWay == false)
        #expect(model.stravaSync?.text == "Done: every activity is as Strava has it.")
        // Finished, so what it brought is pulled.
        #expect(server.requests.dropFirst(before).contains { $0.hasPrefix("GET changes") || $0.hasPrefix("GET activities") })
    }

    /// The server answers with a sync already queued or running rather than queueing another:
    /// a full one is followed as it is.
    @Test func oneAlreadyUnderWayIsFollowedNotQueuedAgain() async throws {
        try await loggedIn()
        model.stravaSyncPollInterval = .seconds(60)  // so the job stays queued while this runs
        await model.startFullStravaSync()
        await model.startFullStravaSync()  // the button waits, but a second tap is harmless
        #expect(server.withState { $0.stravaSyncs.count } == 1)
        model.stravaSync = nil  // as if the app had been closed while it ran
        await model.startFullStravaSync()
        #expect(server.withState { $0.stravaSyncs.count } == 1)  // the server answered with the same job
        #expect(model.stravaSync?.jobID == "strava-sync-1")
        #expect(model.stravaSync?.full == true)
        #expect(model.stravaSync?.text == "Waiting its turn on the server.")
        model.stravaSyncFollower?.cancel()
    }

    /// An ordinary update was under way (`full: false`, the server's 0.73.0): it's followed, and
    /// once it's done the full sync is asked for again, by the app, once.
    @Test func anUpdateUnderWayIsFollowedThenEverythingAskedForAgain() async throws {
        try await loggedIn()
        server.withState {
            $0.stravaSyncs = [FakeStravaSync(jobID: "strava-sync-1", full: false)]
            $0.jobs["strava-sync-1"] = "queued"
        }
        model.stravaSyncPollInterval = .seconds(60)
        await model.startFullStravaSync()
        #expect(model.stravaSync?.full == false)
        #expect(model.stravaSync?.text == "An update from Strava was already under way. Once it's done, this asks for everything.")
        model.stravaSyncFollower?.cancel()
        await followed()

        model.stravaSyncPollInterval = .milliseconds(1)
        await model.followStravaSync()
        // The update, then a full sync of its own, asked for once the update was done.
        #expect(server.withState { $0.stravaSyncs } == [
            FakeStravaSync(jobID: "strava-sync-1", full: false), FakeStravaSync(jobID: "strava-sync-2", full: true)
        ])
        #expect(model.stravaSync?.jobID == "strava-sync-2")
        #expect(model.stravaSync?.askedAgain == true)
        #expect(model.stravaSync?.text == "Done: every activity is as Strava has it.")
    }

    /// Asked again, and another update was under way by then: it's said, not asked a third time.
    @Test func itAsksAgainOnlyOnce() {
        var state = StravaSyncState(jobID: "strava-sync-1", progress: .finished, full: false)
        #expect(state.asksAgain)
        #expect(state.text == "The update that was under way is done. Asking for everything now.")
        state.askedAgain = true
        #expect(!state.asksAgain)
        #expect(state.text == "The update that was under way is done, but it didn't get everything. Start this again.")
        state.progress = .failed
        #expect(state.text == "It didn't finish. Try again later.")
        #expect(!StravaSyncState(jobID: "strava-sync-1", progress: .failed, full: false).asksAgain)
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
        #expect(!InviteView.isShown(for: profile))  // nor Settings' Invite someone
        await model.startFullStravaSync()
        #expect(model.stravaSync?.text == "Only the server's admins can get everything from Strava again.")
        #expect(server.withState { $0.stravaSyncs }.isEmpty)
        server.withState { $0.user.isSuperuser = true }
        await model.refresh(everything: true)
        let pulled = try ModelContext(model.container).fetch(FetchDescriptor<CachedProfile>()).first
        #expect(AppModel.mayStartFullStravaSync(pulled))
        #expect(InviteView.isShown(for: pulled))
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
