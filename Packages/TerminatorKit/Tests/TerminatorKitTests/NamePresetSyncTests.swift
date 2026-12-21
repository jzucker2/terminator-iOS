import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// The name presets in the cache and the outbox (0.43.0), against the fake server.
    @Suite("Name presets offline", .serialized)
    struct NamePresetSyncTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            return SyncEngine(api: api, store: await SyncStore.make(container: container))
        }

        func shown() throws -> CachedNamePresets? {
            try ModelContext(container).fetch(FetchDescriptor<CachedNamePresets>()).first
        }

        func pending() throws -> [PendingOperation] {
            try ModelContext(container).fetch(FetchDescriptor<PendingOperation>())
        }

        func issues() throws -> [String] {
            try ModelContext(container).fetch(FetchDescriptor<SyncIssue>()).map(\.message)
        }

        static let defaults = FakeTerminatorServer.State.defaultNamePresets
        static let runs = NamePresetChange(sport: "Run", names: ["Tempo", "Long run"])

        @Test func aPullKeepsTheServersPresets() async throws {
            let engine = try await makeEngine()
            #expect(await engine.sync().outcome == .succeeded)
            let kept = try #require(try shown())
            #expect(kept.presets == NamePresets(presets: Self.defaults, defaults: true))
            #expect(kept.syncState == .synced)
        }

        @Test func aChangeOfflineShowsAtOnceAndIsSentLater() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changeNamePresets(Self.runs)
            #expect(try shown()?.presets.forSport("Run") == ["Tempo", "Long run"])
            #expect(try shown()?.presets.defaults == false)
            #expect(try shown()?.syncState == .pendingUpdate)
            await engine.sync()  // a pull while it waits keeps it
            #expect(try shown()?.presets.forSport("Run") == ["Tempo", "Long run"])
            server.isOffline = false
            #expect(await engine.sync().outcome == .succeeded)
            #expect(server.withState { $0.namePresetsNow["Run"] } == ["Tempo", "Long run"])
            #expect(try shown()?.syncState == .synced)
            #expect(try shown()?.presets.forSport("Workout") == Self.defaults["Workout"])
            #expect(try pending().isEmpty)
        }

        @Test func twoChangesToASportSendOnlyTheLastAndRemovingOneSendsADelete() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changeNamePresets(Self.runs)
            try await engine.changeNamePresets(NamePresetChange(sport: "Run", names: ["Easy"]))
            try await engine.changeNamePresets(NamePresetChange(sport: "Workout", names: []))  // removed
            #expect(try pending().count == 2)
            #expect(try shown()?.presets.sports == ["Run"])
            server.isOffline = false
            await engine.sync()
            #expect(server.withState { $0.namePresetsNow } == ["Run": ["Easy"]])
            #expect(try shown()?.presets == NamePresets(presets: ["Run": ["Easy"]], defaults: false))
        }

        @Test func aRefusedChangeGivesTheServersBackAndSaysSo() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changeNamePresets(Self.runs)
            // Meanwhile, elsewhere, the presets reached the most sport types: only the server can tell.
            let full = Dictionary(uniqueKeysWithValues: (1...NamePresets.maxSports).map { ("Sport\($0)", ["A name"]) })
            server.withState { $0.namePresets = full }
            server.isOffline = false
            await engine.sync()
            #expect(try shown()?.presets.presets == full)
            #expect(try shown()?.syncState == .synced)
            #expect(try issues() == ["Couldn't change Run's name presets: Presets for at most 50 sport types."])
            #expect(try pending().isEmpty)
        }

        @Test func aChangeTheServerWouldRefuseIsntQueued() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let tooMany = NamePresetChange(sport: "Run", names: (0...NamePresets.maxNamesPerSport).map { "Name \($0)" })
            await #expect(throws: NamePresetChange.Problem.self) { try await engine.changeNamePresets(tooMany) }
            #expect(try pending().isEmpty)
            #expect(try shown()?.presets.forSport("Run") == [])
        }

        @Test func aChangeBeforeTheFirstPullIsRefused() async throws {
            let engine = try await makeEngine()
            await #expect(throws: NamePresetChange.Problem.self) { try await engine.changeNamePresets(Self.runs) }
            #expect(try pending().isEmpty)
        }

        @Test func aChangeMadeWhileOneIsBeingSentWaitsBesideIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.gate.hold("PUT users/me/name-presets/Run")
            try await engine.changeNamePresets(Self.runs)
            await server.gate.arrival(of: "PUT users/me/name-presets/Run")  // being sent
            try await engine.changeNamePresets(NamePresetChange(sport: "Run", names: ["Easy"]))
            #expect(try pending().count == 2)  // the one being sent isn't replaced
            // The one being sent answers first: the newer still shows on top of its answer.
            server.gate.release("PUT users/me/name-presets/Run")
            await engine.sync()
            await engine.sync()
            #expect(server.withState { $0.namePresetsNow["Run"] } == ["Easy"])
            #expect(try shown()?.presets.forSport("Run") == ["Easy"])
            #expect(try shown()?.syncState == .synced)
        }

        @Test func sentAgainAfterALostAnswerStoresTheSame() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changeNamePresets(Self.runs)
            // As if an earlier try was stored and its answer lost.
            server.withState { $0.namePresets = Self.defaults.merging(["Run": ["Tempo", "Long run"]]) { $1 } }
            server.isOffline = false
            await engine.sync()
            #expect(server.withState { $0.namePresetsNow["Run"] } == ["Tempo", "Long run"])
            #expect(try shown()?.syncState == .synced)
            #expect(try issues().isEmpty)
        }

        @Test func resettingTakesTheServersDefaultsButWaitsForWhatsQueued() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changeNamePresets(Self.runs)
            await #expect(throws: NamePresetChange.Problem.self) { try await engine.resetNamePresets() }
            server.isOffline = false
            await engine.sync()
            try await engine.resetNamePresets()
            #expect(server.withState { $0.namePresets } == nil)
            #expect(try shown()?.presets == NamePresets(presets: Self.defaults, defaults: true))
        }

        @Test func resettingOfflineSaysSoAndChangesNothing() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            try await engine.changeNamePresets(Self.runs)
            await engine.sync()
            server.isOffline = true
            await #expect(throws: (any Error).self) { try await engine.resetNamePresets() }
            #expect(try shown()?.presets.forSport("Run") == ["Tempo", "Long run"])
        }

        @Test func aResetAnsweredAfterLoggingOutIsntStored() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let route = "DELETE users/me/name-presets"
            server.gate.hold(route)
            let resetting = Task { try await engine.resetNamePresets() }
            await server.gate.arrival(of: route)
            // As log out does: syncs stopped, then the cache wiped.
            await engine.cancelSyncs()
            try await engine.store.wipe()
            server.gate.release(route)
            _ = try? await resetting.value
            #expect(try shown() == nil)
        }

        @Test func loggingOutForgetsThem() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            try await engine.store.wipe()
            #expect(try shown() == nil)
        }

        @Test func aVersion16StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            do {
                let schema = Schema(versionedSchema: SchemaV16.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: .setRotation(rules: .none)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation == .setRotation(rules: .none))
            #expect(try migrated.fetch(FetchDescriptor<CachedNamePresets>()).isEmpty)
        }
    }
}

/// A change to one sport's names, made on the presets as the server would.
@Suite("A name preset change") struct NamePresetChangeTests {
    static let presets = NamePresets(presets: ["Workout": ["Leg day"]], defaults: true)

    @Test func tidiesTheNamesAsTheServerStoresThem() {
        #expect(NamePresetChange(sport: "Run", names: ["  Long   run ", "", "Long run", "Tempo"]).names == ["Long run", "Tempo"])
    }

    @Test func settingAndRemovingASport() {
        let added = Self.presets.applying(NamePresetChange(sport: "Run", names: ["Tempo"]))
        #expect(added.presets == ["Workout": ["Leg day"], "Run": ["Tempo"]])
        #expect(added.defaults == false)
        #expect(added.applying(NamePresetChange(sport: "Run", names: [])).presets == ["Workout": ["Leg day"]])
    }

    @Test func aChangeThatChangesNothingKeepsTheDefaults() {
        // As the server's `set_for_sport`: a user on the defaults stays on them.
        #expect(Self.presets.applying(NamePresetChange(sport: "Workout", names: ["Leg day"])).defaults)
        #expect(Self.presets.applying(NamePresetChange(sport: "Run", names: [])).defaults)
    }

    @Test func refusesWhatTheServerWould() {
        let long = String(repeating: "a", count: NamePresets.maxNameLength + 1)
        #expect(throws: NamePresetChange.Problem.self) { try NamePresetChange(sport: "Run", names: [long]).checked(against: Self.presets) }
        #expect(throws: NamePresetChange.Problem.self) { try NamePresetChange(sport: " ", names: ["A"]).checked(against: Self.presets) }
        let full = NamePresets(
            presets: Dictionary(uniqueKeysWithValues: (1...NamePresets.maxSports).map { ("Sport\($0)", ["A"]) }), defaults: false
        )
        #expect(throws: NamePresetChange.Problem.self) { try NamePresetChange(sport: "Run", names: ["A"]).checked(against: full) }
        #expect(throws: Never.self) { try NamePresetChange(sport: "Sport1", names: []).checked(against: full) }
    }
}
