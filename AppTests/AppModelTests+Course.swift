import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// An injury's course: read from the server as its page shows it (online only, not cached).
extension AppModelTests {
    private func injury(_ name: String) throws -> CachedInjury? {
        try model.container.mainContext.fetch(FetchDescriptor<CachedInjury>()).first { $0.name == name }
    }

    @Test func anInjurysCourseIsReadAndNarrowed() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let calf = try #require(try injury("Sore calf"))
        let all = try await model.injuryCourse(calf.remoteID, filter: CourseFilter())
        #expect(all.flatMap(\.activities).count == 4)
        let runs = try await model.injuryCourse(calf.remoteID, filter: CourseFilter(sportTypes: ["Run"]))
        #expect(Set(runs.flatMap(\.activities).compactMap(\.sportType)) == ["Run"])
        #expect(server.requests.contains { $0.hasPrefix("GET injuries/") && $0.hasSuffix("/course") })
    }

    @Test func anInjuryNotSentYetHasNoCourse() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await #expect(throws: APIError.self) { try await model.injuryCourse(nil, filter: CourseFilter()) }
    }

    @Test func aCourseOfflineSaysWhy() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let calf = try #require(try injury("Sore calf"))
        server.isOffline = true
        await #expect(throws: (any Error).self) { try await model.injuryCourse(calf.remoteID, filter: CourseFilter()) }
    }

    @Test func theFilterOffersEachPresetOnceAndNamesNoSport() {
        let presets = NamePresets(presets: ["Workout": ["Leg day", "Core"], "WeightTraining": ["leg DAY", "Arms"]], defaults: false)
        // By sport type (WeightTraining before Workout), then in the user's order; repeats once.
        #expect(InjuryCourseView.presets(presets) == ["leg DAY", "Arms", "Core"])
        #expect(InjuryCourseView.sportName("unknown") == "No sport")
        #expect(InjuryCourseView.filterSport(nil) == "unknown")
        #expect(InjuryCourseView.filterSport("") == "unknown")
        #expect(InjuryCourseView.filterSport("Run") == "Run")
        #expect(InjuryCourseView.sportName("TrailRun") == "Trail Run")
    }
}
