import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// The whole app with no network: launched from what an earlier launch saved, and brought back
/// to the foreground.
extension AppModelTests {
    private func rows<Model: PersistentModel>(_ type: Model.Type, in model: AppModel) throws -> [Model] {
        try ModelContext(model.container).fetch(FetchDescriptor<Model>())
    }

    /// A store on disk and a login kept, as a phone has them from one launch to the next.
    private func phone(in folder: URL) -> AppConfiguration {
        var configuration = AppConfiguration.fake(server: server)
        configuration.inMemoryStore = false
        configuration.storeURL = folder.appending(path: "Terminator.store")
        return configuration
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    @Test func launchedOfflineItShowsWhatsSavedAndSendsItsChangesLater() async throws {
        try await withFolder { folder in
            let phone = phone(in: folder)
            let first = AppModel(configuration: phone)
            await first.start()
            try await first.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
            let activity = try #require(server.withState { $0.activities.first })
            server.isOffline = true
            try await first.rename(activity: activity.id, to: "Named on a plane", onStrava: false)
            await first.refresh()

            // Killed, and launched again, still offline.
            let second = AppModel(configuration: phone)
            await second.start()
            #expect(second.phase == .loggedIn)  // on its tabs, not the login screen
            await second.refresh()
            #expect(second.phase == .loggedIn)
            #expect(second.isOffline)
            #expect(try rows(CachedActivity.self, in: second).count == 4)
            #expect(try rows(CachedActivity.self, in: second).contains { $0.displayName == "Named on a plane" })
            #expect(try rows(PendingOperation.self, in: second).count == 1)
            #expect(try rows(SyncIssue.self, in: second).isEmpty)

            server.isOffline = false
            await second.refresh()  // as the network coming back does
            #expect(second.lastReport?.outcome == .succeeded)
            #expect(try rows(PendingOperation.self, in: second).isEmpty)
            #expect(server.withState { $0.activities.first { $0.id == activity.id }?.displayName } == "Named on a plane")
        }
    }

    @Test func broughtBackOfflineNothingIsUndone() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.isOffline = true
        try await model.addMeasurement(NewMeasurement(kind: .waist, value: 80, unit: "cm", measuredAt: .now), localID: UUID())
        await model.refresh()  // as coming back to the foreground does, twice
        await model.refresh()
        #expect(model.phase == .loggedIn)
        #expect(model.isOffline)
        #expect(try rows(CachedMeasurement.self, in: model).count == 3)
        #expect(try rows(SyncIssue.self, in: model).isEmpty)

        server.isOffline = false
        await model.refresh()
        #expect(try rows(PendingOperation.self, in: model).isEmpty)
        #expect(server.withState { $0.measurements.count } == 3)
    }

    @Test func activitiesFilterIsRememberedUntilLogOut() async throws {
        let suite = "filter-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var configuration = AppConfiguration.fake(server: server)
        configuration.filterDefaults = defaults
        let first = AppModel(configuration: configuration)
        await first.start()
        try await first.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        first.activityFilter = ActivityFilter(sportTypes: ["Run"])

        let second = AppModel(configuration: configuration)
        await second.start()
        #expect(second.activityFilter == ActivityFilter(sportTypes: ["Run"]))
        await second.logOut()
        #expect(second.activityFilter.isEmpty)
        #expect(ActivityFilter.saved(in: defaults).isEmpty)
    }

    @Test func freeingUpSpaceSaysWhatsSavedAndLetsTheListAskAgain() async throws {
        try await withFolder { folder in
            let model = AppModel(configuration: phone(in: folder))
            await model.start()
            try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
            let summary = try #require(await model.savedData())
            #expect(summary.saved == SavedDataCounts(activities: 4, measurements: 2, days: 5))
            #expect(summary.older.isEmpty)
            #expect(try #require(summary.size) > 0)
            model.olderActivities = .none
            try await model.freeUpSpace()
            #expect(model.olderActivities == .unknown)
            #expect(await model.savedData()?.saved == summary.saved)
        }
    }

    /// A filter whose only matches were removed: the list reads on for them, rather than saying
    /// there are none.
    @Test func aFilterNothingCachedMatchesLooksFurtherWhileThereAreOlderOnes() {
        for older in [OlderActivitiesState.unknown, .more, .loading, .failed("offline")] {
            #expect(EmptyActivities(cached: 600, matching: 0, older: older) == .lookingFurther)
        }
        #expect(EmptyActivities(cached: 600, matching: 0, older: .none) == .nothingMatches)
        #expect(EmptyActivities(cached: 0, matching: 0, older: .unknown) == .noActivities)
        #expect(EmptyActivities(cached: 600, matching: 1, older: .more) == nil)
    }

    @Test func whatFreeingUpSpaceRemovesInWords() {
        #expect(SavedDataView.words(SavedDataCounts(activities: 12, days: 1)) == "12 activities and 1 day")
        #expect(SavedDataView.freed(from: 14_000_000, to: 5_000_000).hasPrefix("Freed up 9"))
        #expect(SavedDataView.freed(from: 5_000_000, to: 5_000_000) == "Done.")
        #expect(SavedDataView.freed(from: nil, to: nil) == "Done.")
    }
}
