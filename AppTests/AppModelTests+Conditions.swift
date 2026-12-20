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

    @Test func lookingUpWhatsMissingSaysWhatCameOfIt() async throws {
        try await loggedInAndSynced()
        #expect(await model.lookUpMissingConditions().hasPrefix("Looking them up."))
        #expect(await model.lookUpMissingConditions().hasPrefix("Already looking them up."))
        #expect(server.withState { $0.conditions.lookupsAsked } == 2)
        server.isOffline = true
        #expect(await !model.lookUpMissingConditions().hasPrefix("Looking"))  // the error, said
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
