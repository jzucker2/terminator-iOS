import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Weather and air quality (the server's 0.84.0 and 0.86.0): each activity's, read when its page
/// opens and kept for offline; which sources the server offers, for Settings; and "Look up missing".
extension AppModelTests {
    private func loggedInAndSynced() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.refresh()
    }

    private func cached(_ id: UUID) throws -> CachedActivity? {
        try model.container.mainContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == id })).first
    }

    @Test func anActivitysConditionsAreReadAndKeptForOffline() async throws {
        try await loggedInAndSynced()
        let id = server.withState { $0.activities[0].id }
        #expect(try cached(id)?.conditions == nil)  // not in a pull
        await model.loadConditions(id)
        let kept = try #require(try cached(id)?.conditions)
        #expect(kept == server.withState { $0.conditions.byActivity[id] })
        #expect(server.requests.contains("GET activities/\(id.uuidString.lowercased())/conditions"))

        // A read that fails (offline) leaves what's kept.
        server.isOffline = true
        await model.loadConditions(id)
        #expect(try cached(id)?.conditions == kept)
    }

    /// Looked up since the page last read them: the next read replaces what's kept.
    @Test func aLaterAnswerReplacesTheKeptOne() async throws {
        try await loggedInAndSynced()
        let id = server.withState { $0.activities[1].id }
        await model.loadConditions(id)
        #expect(try cached(id)?.conditions?.isEmpty == true)
        server.withState { $0.conditions.byActivity[id] = FakeTerminatorServer.sampleConditions(at: .now) }
        await model.loadConditions(id)
        #expect(try cached(id)?.conditions?.weatherSources.count == 2)
    }

    /// The server's sources are kept for Settings, and a log out forgets them for the next server.
    @Test func theServersSourcesAreKeptUntilLogOut() async throws {
        UserDefaults.standard.removeObject(forKey: AppModel.conditionsKey)
        defer { UserDefaults.standard.removeObject(forKey: AppModel.conditionsKey) }
        server.withState { $0.conditions.offered.airQuality = ConditionsSource(configured: false, daysBack: 365) }
        try await loggedInAndSynced()
        await model.loadClientConfig()
        let offered = try #require(AppModel.offeredConditions(UserDefaults.standard.data(forKey: AppModel.conditionsKey)))
        #expect(!offered.airQuality.configured && offered.weather.on && offered.openMeteo.daysBack == 730)
        await model.logOut()
        #expect(UserDefaults.standard.data(forKey: AppModel.conditionsKey) == nil)
    }

    /// The model's waits shortened, so following the job and the lookups takes no time.
    private func followQuickly() {
        model.lookupPollInterval = .milliseconds(1)
        model.lookupProgressInterval = .milliseconds(1)
    }

    @Test func lookingUpWhatsMissingSaysWhatItQueuedThenWhatItFound() async throws {
        try await loggedInAndSynced()
        followQuickly()
        let result = ConditionsLookupResult(activities: 20, queued: 8, deferred: 12)
        let done = ConditionsLookupProgress(
            lookups: 8, finished: 8, found: 3, done: true, byKind: ["weather": .init(lookups: 8, found: 3)]
        )
        server.withState {
            $0.conditions.lookupResult = result
            $0.conditions.lookupProgress = [ConditionsLookupProgress(lookups: 8, waiting: 8, done: false), done]
        }
        await model.lookUpMissingConditions()
        // The fake's job starts at the first ask and finishes at the second; then the lookups,
        // waiting, then done.
        #expect(model.conditionsLookup == ConditionsLookupState(message: result.message, progress: done.message))
        #expect(server.withState { $0.conditions.lookupsAsked } == 1)
        #expect(server.withState { $0.conditions.lookupProgressAsked } == 2)  // not asked again once done
    }

    /// The button tapped twice: asked once, followed once, and what the first says stays.
    @Test func lookingUpTwiceAtOnceAsksOnce() async throws {
        try await loggedInAndSynced()
        followQuickly()
        let route = "POST activities/conditions/lookup-missing"
        server.gate.hold(route)
        let first = Task { await model.lookUpMissingConditions() }
        await server.gate.arrival(of: route)
        // Released at once below. If the second asked too, it would wait here for good: then after 5
        // seconds, so the test fails rather than hangs.
        let release = Task {
            try? await Task.sleep(for: .seconds(5))
            server.gate.release(route)
        }
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.running == true)
        release.cancel()
        await first.value
        #expect(server.withState { $0.conditions.lookupsAsked } == 1)
        #expect(model.conditionsLookup?.running == false)
        // Done: it can be asked again.
        await model.lookUpMissingConditions()
        #expect(server.withState { $0.conditions.lookupsAsked } == 2)
    }

    @Test func lookupsStillGoingWhenItStopsFollowingSaySo() async throws {
        try await loggedInAndSynced()
        followQuickly()
        model.lookupProgressPolls = 3
        let going = ConditionsLookupProgress(lookups: 4, running: 1, finished: 1, found: 1, done: false)
        server.withState { $0.conditions.lookupProgress = [going] }
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.progress == going.message! + " The rest go on: look back here later.")
        #expect(model.conditionsLookup?.running == false)  // pressing again is allowed
        #expect(server.withState { $0.conditions.lookupProgressAsked } == 3)

        // Opening Settings again asks once more, and once they're done says what they found,
        // under what the press queued.
        let queued = model.conditionsLookup?.message
        let done = ConditionsLookupProgress(lookups: 4, finished: 4, found: 3, done: true)
        server.withState { $0.conditions.lookupProgress = [done] }
        await model.resumeConditionsLookup()
        #expect(model.conditionsLookup == ConditionsLookupState(message: queued, progress: done.message))
        // Done: opening it again asks no more.
        await model.resumeConditionsLookup()
        #expect(server.withState { $0.conditions.lookupProgressAsked } == 4)
    }

    @Test func lookupsStillGoingWhenSettingsOpensAgainAreFollowedOn() async throws {
        try await loggedInAndSynced()
        followQuickly()
        model.lookupProgressPolls = 1
        let going = ConditionsLookupProgress(lookups: 4, running: 1, finished: 1, done: false)
        let done = ConditionsLookupProgress(lookups: 4, finished: 4, done: true)
        server.withState { $0.conditions.lookupProgress = [going] }
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.unfinished == true)
        model.lookupProgressPolls = 5
        server.withState { $0.conditions.lookupProgress = [going, going, done]; $0.conditions.lookupProgressAsked = 0 }
        await model.resumeConditionsLookup()
        #expect(model.conditionsLookup?.progress == done.message)
        #expect(model.conditionsLookup?.running == false)
        #expect(model.conditionsLookup?.unfinished == false)
    }

    @Test func noLookupsToFollowShowOnlyWhatWasQueued() async throws {
        try await loggedInAndSynced()
        followQuickly()
        // Nothing was missing: the server has no lookups to count.
        server.withState {
            $0.conditions.lookupResult = ConditionsLookupResult(activities: 0, queued: 0)
            $0.conditions.lookupProgress = [ConditionsLookupProgress(lookups: 0, done: true)]
        }
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup == ConditionsLookupState(message: "Nothing to look up."))

        // And a 404 (the press forgotten, as after a week) stops following, saying nothing more.
        server.withState { $0.conditions.lookupProgress = [] }
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup == ConditionsLookupState(message: "Nothing to look up."))
    }

    @Test func lookupsUnderWayArePickedUpWhenSettingsOpens() async throws {
        try await loggedInAndSynced()
        followQuickly()
        // Not pressed (404), or pressed with every lookup done: nothing to show.
        await model.resumeConditionsLookup()
        #expect(model.conditionsLookup == nil)
        server.withState {
            $0.conditions.lookupPressed = true
            $0.conditions.lookupProgress = [ConditionsLookupProgress(lookups: 2, finished: 2, found: 2, done: true)]
        }
        await model.resumeConditionsLookup()
        #expect(model.conditionsLookup == nil)

        // Pressed before the app opened, and still going: followed until done.
        let done = ConditionsLookupProgress(lookups: 2, finished: 2, found: 1, done: true)
        server.withState {
            $0.conditions.lookupProgressAsked = 0
            $0.conditions.lookupProgress = [ConditionsLookupProgress(lookups: 2, waiting: 2, done: false), done]
        }
        await model.resumeConditionsLookup()
        #expect(model.conditionsLookup == ConditionsLookupState(progress: done.message))
        // One followed here already isn't asked about again.
        await model.resumeConditionsLookup()
        #expect(server.withState { $0.conditions.lookupProgressAsked } == 2)
    }

    @Test func lookupsFollowedAsTheUserLogsOutArentShown() async throws {
        try await loggedInAndSynced()
        followQuickly()
        let route = "GET activities/conditions/lookup-missing"
        server.gate.hold(route)
        let following = Task { await model.lookUpMissingConditions() }
        await server.gate.arrival(of: route)
        await model.logOut()
        server.gate.release(route)
        await following.value
        #expect(model.conditionsLookup == nil)  // the answer was the last user's
    }

    @Test func aLookupStillQueuedSaysSoAndOneThatFailsSaysWhy() async throws {
        try await loggedInAndSynced()
        followQuickly()
        model.lookupPolls = 0  // neither followed: what's said when it's queued stands
        model.lookupProgressPolls = 0
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Looking them up.") == true)
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Already looking them up.") == true)
        #expect(model.conditionsLookup?.running == false)

        model.lookupPolls = 30
        model.lookupProgressPolls = 120
        server.withState { $0.stravaSyncFails = true; $0.jobs = [:] }  // the fake's jobs then fail
        let asked = server.withState { $0.conditions.lookupProgressAsked }
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Couldn't look them up: ") == true)
        #expect(server.withState { $0.conditions.lookupProgressAsked } == asked)  // a failed press has none to follow

        server.isOffline = true
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Looking") == false)  // the error, said
        await model.logOut()
        #expect(model.conditionsLookup == nil)
    }

    @Test func aSwitchChangesAtOnceAndIsSent() async throws {
        try await loggedInAndSynced()
        try await model.setPreferences(.lookUp(.airQuality, on: false))
        let profile = try #require(try model.container.mainContext.fetch(FetchDescriptor<CachedProfile>()).first)
        #expect(profile.lookUpAirQuality == false)
        await model.refresh()
        #expect(server.withState { $0.user.lookUpAirQuality } == false)
    }
}
