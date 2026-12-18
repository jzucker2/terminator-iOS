import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// The server's 0.71.0's measurement goals and admin flag on the cached profile (SchemaV12, 0.27.0).
extension StoreSuites.PreferencesSyncTests {
    @Test func aPullKeepsTheGoalsAndWhetherTheUserIsAnAdmin() async throws {
        server.withState { $0.user.isSuperuser = true }
        let engine = try await makeEngine()
        #expect(await engine.sync().outcome == .succeeded)
        let row = try profile()
        #expect(row.measurementGoals == [.weight: .lose])
        #expect(row.isSuperuser == true)
        #expect(row.serverPreferences?.measurementGoals == ["weight": "lose"])
    }

    @Test func goalsChangeOfflineAKindAtATime() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        try await engine.changePreferences(.measurementGoal(.keep, for: .waist))
        try await engine.changePreferences(.measurementGoal(.gain, for: .weight))
        try await engine.changePreferences(.measurementGoal(nil, for: .weight))  // replaces the one before
        #expect(try profile().measurementGoals == [.waist: .keep])
        #expect(try Set(pending().map(\.entityKey)) == ["preferences:measurement_goals.waist", "preferences:measurement_goals.weight"])
        #expect(try waits(.measurementGoals))
        #expect(try !waits(.general))
        // A pull while they wait keeps them on show.
        try await engine.store.applyProfile(server.withState { $0.user })
        #expect(try profile().measurementGoals == [.waist: .keep])
        server.isOffline = false
        #expect(await engine.sync().outcome == .succeeded)
        #expect(server.withState { $0.user.measurementGoals } == ["waist": "keep"])
        #expect(patches() == 2)
        #expect(try profile().measurementGoals == [.waist: .keep])
        #expect(try !waits(.measurementGoals))
    }

    /// A 0.26.0 store (SchemaV11) on disk, with a queued goal and a server copy without goals,
    /// opens as SchemaV12; the pull fills in the goals and the admin flag, and keeps the queued one.
    @Test func aVersion11StoreOnDiskMigratesAndFillsTheGoalsOnThePull() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Terminator.store")
        let user = server.withState { $0.user }
        // What 0.26.0 stored: its `Preferences`, which had no goals.
        var stored = try #require(
            try JSONSerialization.jsonObject(with: JSONCoding.makeEncoder().encode(Preferences(user))) as? [String: Any]
        )
        #expect(stored.removeValue(forKey: "measurementGoals") != nil)
        do {
            let schema = Schema(versionedSchema: SchemaV11.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(old)
            let row = SchemaV11.CachedProfile(userID: user.id, email: user.email, units: "metric")
            row.timeZone = "Europe/Paris"
            row.serverPreferencesData = try JSONSerialization.data(withJSONObject: stored)
            context.insert(row)
            context.insert(try PendingOperation(operation: .updatePreferences(.measurementGoal(.keep, for: .waist))))
            try context.save()
        }
        let migrated = try TerminatorStore.makeContainer(url: url)
        let row = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedProfile>()).first)
        #expect(row.timeZone == "Europe/Paris")
        #expect(row.measurementGoalsJSON == nil && row.isSuperuser == nil)  // until the next pull
        #expect(row.measurementGoals.isEmpty)
        #expect(try #require(row.serverPreferences).measurementGoals == nil)  // 0.26.0's copy still reads

        let store = await SyncStore.make(container: migrated)
        try await store.applyProfile(user)
        let pulled = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedProfile>()).first)
        #expect(pulled.measurementGoals == [.weight: .lose, .waist: .keep])  // the server's, and the queued one
        #expect(pulled.isSuperuser == false)
    }
}
