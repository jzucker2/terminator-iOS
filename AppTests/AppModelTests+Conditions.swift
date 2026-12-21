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

    @Test func lookingUpWhatsMissingSaysWhatItQueued() async throws {
        try await loggedInAndSynced()
        model.lookupPollInterval = .milliseconds(1)
        let result = ConditionsLookupResult(activities: 20, queued: 8, deferred: 12)
        server.withState { $0.conditions.lookupResult = result }
        await model.lookUpMissingConditions()
        // The fake's job starts at the first ask and finishes at the second.
        #expect(model.conditionsLookup == ConditionsLookupState(message: result.message))
        #expect(server.withState { $0.conditions.lookupsAsked } == 1)
    }

    @Test func aLookupStillQueuedSaysSoAndOneThatFailsSaysWhy() async throws {
        try await loggedInAndSynced()
        model.lookupPollInterval = .milliseconds(1)
        model.lookupPolls = 0  // not followed: what's said when it's queued stands
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Looking them up.") == true)
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Already looking them up.") == true)
        #expect(model.conditionsLookup?.running == false)

        model.lookupPolls = 30
        server.withState { $0.stravaSyncFails = true; $0.jobs = [:] }  // the fake's jobs then fail
        await model.lookUpMissingConditions()
        #expect(model.conditionsLookup?.message?.hasPrefix("Couldn't look them up: ") == true)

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
