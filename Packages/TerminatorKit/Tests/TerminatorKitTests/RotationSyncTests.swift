import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// The workout rotation's rules in the cache and the outbox, against the fake server.
    @Suite("The workout rotation's rules offline", .serialized)
    struct RotationSyncTests {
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

        func rotation() throws -> [CachedRotation] {
            try ModelContext(container).fetch(FetchDescriptor<CachedRotation>())
        }

        func pending() throws -> [PendingOperation] {
            try ModelContext(container).fetch(FetchDescriptor<PendingOperation>())
        }

        func issues() throws -> [String] {
            try ModelContext(container).fetch(FetchDescriptor<SyncIssue>()).map(\.message)
        }

        static let twoDays = RotationRules(days: [["Leg day", "Full body"], ["Upper body"]], showOnHome: false, paused: ["Full body"])

        @Test func aPullKeepsTheServersRules() async throws {
            let engine = try await makeEngine()
            #expect(await engine.sync().outcome == .succeeded)
            let kept = try #require(try rotation().first)
            #expect(try rotation().count == 1)
            #expect(kept.rules == FakeTerminatorServer.sampleRotationRules)
            #expect(kept.syncState == .synced)
        }

        @Test func aServerWithoutRulesLeavesNoneAndTheSyncStillSucceeds() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.rotationRules = nil }  // answers 404
            #expect(await engine.sync().outcome == .succeeded)
            #expect(try rotation().isEmpty)
        }

        @Test func aChangeOfflineShowsAtOnceAndIsSentLater() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.setRotation(Self.twoDays)
            let shown = try #require(try rotation().first)
            #expect(shown.rules == Self.twoDays)
            #expect(shown.syncState == .pendingUpdate)
            await engine.sync()  // a pull while it waits keeps it
            #expect(try rotation().first?.rules == Self.twoDays)

            server.isOffline = false
            #expect(await engine.sync().outcome == .succeeded)
            #expect(server.withState { $0.rotationRules } == Self.twoDays)
            #expect(try rotation().first?.syncState == .synced)
            #expect(try rotation().first?.rules == Self.twoDays)
            #expect(try pending().isEmpty)
            // Not shown on Home any more: the same sync's pull of Home says so.
            #expect(try ModelContext(container).fetch(FetchDescriptor<CachedHome>()).first?.rotation == nil)
        }

        @Test func twoChangesOfflineSendOnlyTheLast() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.setRotation(Self.twoDays)
            try await engine.setRotation(.none)  // cleared
            #expect(try pending().count == 1)
            server.isOffline = false
            await engine.sync()
            #expect(server.withState { $0.rotationPuts } == 1)
            #expect(server.withState { $0.rotationRules } == RotationRules.none)
            #expect(try rotation().first?.rules.isSetUp == false)
        }

        @Test func aRefusedChangeGivesTheServersBackAndSaysSo() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            // Not one of the user's presets: only the server can tell.
            try await engine.setRotation(RotationRules(days: [["Leg day"], ["Hot yoga"]]))
            server.isOffline = false
            await engine.sync()
            #expect(try rotation().first?.rules == FakeTerminatorServer.sampleRotationRules)
            #expect(try rotation().first?.syncState == .synced)
            #expect(try issues().count == 1)
            #expect(try issues().first?.hasPrefix("Couldn't change your workout rotation") == true)
            #expect(try pending().isEmpty)
        }

        @Test func rulesTheServerWouldRefuseArentQueued() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            await #expect(throws: RotationRulesCheck.Problem.self) {
                try await engine.setRotation(RotationRules(days: [["Leg day"]]))  // one day
            }
            #expect(try pending().isEmpty)
            #expect(try rotation().first?.rules == FakeTerminatorServer.sampleRotationRules)
        }

        @Test func aChangeMadeWhileOneIsBeingSentWaitsBesideIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.gate.hold("PUT rotation/rules")
            try await engine.setRotation(Self.twoDays)
            await server.gate.arrival(of: "PUT rotation/rules")  // being sent
            let newer = RotationRules(days: [["Upper body"], ["Leg day"]])
            try await engine.setRotation(newer)
            #expect(try pending().count == 2)  // the one being sent isn't replaced
            server.gate.release("PUT rotation/rules")
            await engine.sync()
            await engine.sync()
            #expect(server.withState { $0.rotationRules } == newer)
            #expect(try rotation().first?.rules == newer)
            #expect(try rotation().first?.syncState == .synced)
        }

        @Test func sentAgainAfterALostAnswerStoresTheSame() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.setRotation(Self.twoDays)
            // As if an earlier try was stored and its answer lost.
            server.withState { $0.rotationRules = Self.twoDays }
            server.isOffline = false
            await engine.sync()
            #expect(server.withState { $0.rotationRules } == Self.twoDays)
            #expect(try rotation().first?.syncState == .synced)
        }

        @Test func loggingOutForgetsThem() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            try await engine.store.wipe()
            #expect(try rotation().isEmpty)
        }

        @Test func aVersion6StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV6.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
            #expect(try migrated.fetch(FetchDescriptor<CachedRotation>()).isEmpty)
        }
    }
}

/// The server's rules for a rotation's shape (`services/rotation.py`).
@Suite("A rotation's rules, checked as the server does") struct RotationRulesCheckTests {
    @Test func tidiesAsTheServerStoresThem() throws {
        let rules = try RotationRulesCheck.validated(RotationRules(
            days: [["  Leg   day ", "leg day", ""], [], ["Upper body"]], paused: ["LEG DAY", "Yoga"]
        ))
        #expect(rules.days == [["Leg day"], ["Upper body"]])  // repeats, blanks and empty days gone
        #expect(rules.paused == ["Leg day"])  // only what's in a day, spelled as there
    }

    @Test func refusesWhatTheServerRefuses() throws {
        let refused: [RotationRules] = [
            RotationRules(days: [["Leg day"]]),
            RotationRules(days: [["Leg day"], ["leg DAY"]]),
            RotationRules(days: (1...8).map { ["Workout \($0)"] }),
            RotationRules(days: [(1...11).map { "Workout \($0)" }, ["Rest"]])
        ]
        for rules in refused {
            #expect(throws: RotationRulesCheck.Problem.self) { try RotationRulesCheck.validated(rules) }
        }
        // None at all removes the rotation.
        #expect(try RotationRulesCheck.validated(.none) == .none)
    }

    @Test func theEditorsDayNumbersCantSkipOne() throws {
        let workouts = ["Leg day", "Upper body", "Full body", "Core"]
        let chosen = ["Leg day": 1, "Upper body": 2, "Full body": 1]
        #expect(try RotationRulesCheck.days(workouts: workouts) { chosen[$0] } == [["Leg day", "Full body"], ["Upper body"]])
        #expect(throws: RotationRulesCheck.Problem(message: "Day 2 has no workouts: number the days in order.")) {
            try RotationRulesCheck.days(workouts: workouts) { ["Leg day": 1, "Core": 3][$0] }
        }
    }

    @Test func theEditorOffersThePresetsThenWhatsLeftInTheRotation() {
        let presets = NamePresets(presets: ["Yoga": ["Flow"], "Workout": ["Leg day", "Upper body"], "Run": ["leg DAY"]], defaults: false)
        let rules = RotationRules(days: [["Upper body"], ["Old favourite"]])
        let choices = RotationRulesCheck.choices(presets: presets, rules: rules)
        // By sport type's name, each name once (the first spelling), then the rotation's own.
        #expect(choices.map(\.name) == ["leg DAY", "Upper body", "Flow", "Old favourite"])
        #expect(choices.map(\.sport) == ["Run", "Workout", "Yoga", nil])
        // Offline before the presets come: the rotation's own.
        #expect(RotationRulesCheck.choices(presets: nil, rules: rules).map(\.name) == ["Upper body", "Old favourite"])
    }

    @Test func theEditorUnchangedMakesTheSameRules() throws {
        // Stored in another order than the editor lists them, and spelled unlike the preset.
        let current = RotationRules(days: [["Upper body", "leg day"], ["Full body"]], showOnHome: false, paused: ["Full body", "leg day"])
        let presets = NamePresets(presets: ["Workout": ["Leg day", "Full body", "Upper body"]], defaults: false)
        let choices = RotationRulesCheck.choices(presets: presets, rules: current)
        var dayOf: [String: Int] = [:]
        for (index, day) in current.days.enumerated() { for name in day { dayOf[NamePresets.key(name)] = index + 1 } }
        let paused = Set(current.paused.map(NamePresets.key))
        func make() throws -> RotationRules {
            try RotationRulesCheck.rules(
                choices: choices, current: current, dayOf: { dayOf[$0] }, isPaused: { paused.contains($0) }, showOnHome: false
            )
        }
        #expect(try make() == current)  // so Save stays off
        // A workout moved goes after what was already in its day; the rest keep their places.
        dayOf[NamePresets.key("Full body")] = 1
        dayOf[NamePresets.key("Upper body")] = 2
        #expect(try make().days == [["leg day", "Full body"], ["Upper body"]])
    }

    @Test func readsAnOlderServersAnswerWithoutPaused() throws {
        let rules = try JSONCoding.makeDecoder().decode(RotationRules.self, from: Data(#"{"days": [["A"], ["B"]]}"#.utf8))
        #expect(rules == RotationRules(days: [["A"], ["B"]], showOnHome: true, paused: []))
    }
}
