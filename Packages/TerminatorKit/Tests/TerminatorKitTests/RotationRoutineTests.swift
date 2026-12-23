import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// The routines tied to the rotation's workouts (the server's 0.95.0).
    @Suite("The rotation's routines", .serialized)
    struct RotationRoutineTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient
        let push = FakeTerminatorServer.sampleRoutines[0].id, legs = FakeTerminatorServer.sampleRoutines[1].id

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            let engine = SyncEngine(api: api, store: await SyncStore.make(container: container))
            await engine.sync()
            try await engine.refreshRoutines()  // as the editor does, to pick from
            return engine
        }

        func shown() throws -> RotationRules {
            try #require(try ModelContext(container).fetch(FetchDescriptor<CachedRotation>()).first).rules
        }
        func onServer() -> RotationRules { server.withState { $0.rotationRules } }
        func issues() throws -> Int { try ModelContext(container).fetchCount(FetchDescriptor<SyncIssue>()) }

        @Test func aWorkoutsRoutineIsFoundWhateverItsCaseAndSpacing() throws {
            let rules = RotationRules(days: [], routines: ["Leg Day": legs])
            #expect(rules.routine(for: " leg  day") == legs && rules.routine(for: "Legs") == nil)
            #expect(RotationRules.none.routine(for: "Leg Day") == nil)
        }

        @Test func aChangeToTheDaysLeavesTheRoutinesToTheServer() async throws {
            let engine = try await makeEngine()
            server.withState { $0.rotationRules.routines = ["Leg day": legs] }  // on the web, since
            var rules = try shown()
            rules.showOnHome = false
            try await engine.setRotation(rules)
            #expect(try shown().routines == ["Upper body": push])
            await engine.sync()
            #expect(onServer().routines == ["Leg day": legs] && !onServer().showOnHome)
            #expect(try shown().routines == ["Leg day": legs])
        }

        @Test func aRoutinePickedThenTheDaysChangedOfflineAreBothSent() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            var rules = try shown()
            rules.routines = ["Leg day": legs]
            try await engine.setRotation(rules)
            rules = try shown()
            rules.showOnHome = false
            try await engine.setRotation(rules)
            #expect(try shown().routines == ["Leg day": legs])
            server.isOffline = false
            await engine.sync()
            #expect(onServer().routines == ["Leg day": legs] && !onServer().showOnHome)
        }

        @Test func clearingTheRotationKeepsThem() async throws {
            let engine = try await makeEngine()
            try await engine.setRotation(.none)
            await engine.sync()
            #expect(!onServer().isSetUp && onServer().routines == ["Upper body": push])
            #expect(try shown().routines == ["Upper body": push])
        }

        @Test func takenOffAll() async throws {
            let engine = try await makeEngine()
            var rules = try shown()
            rules.routines = [:]
            try await engine.setRotation(rules)
            await engine.sync()
            #expect(onServer().routines == [:])
            #expect(server.withState { $0.home.rotation?.today.routines } == [])
        }

        @Test(arguments: [false, true]) func oneAddedHereGoesByTheServersIDOrIsLeftOutIfRefused(refused: Bool) async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            if refused { server.withState { $0.failingRoutes["POST routines"] = 422 } }
            let id = try await engine.addRoutine(RoutineFields(name: "Mine"))
            var rules = try shown()
            rules.routines?["Leg day"] = id
            try await engine.setRotation(rules)
            server.isOffline = false
            await engine.sync()
            let made = server.withState { $0.routines.first?.id }
            #expect((made == nil) == refused)
            #expect(onServer().routine(for: "Leg day") == made && onServer().routine(for: "Upper body") == push)
            #expect(try shown().routines == onServer().routines)
            #expect(try issues() == (refused ? 1 : 0))
        }

        /// Picked in place of another, then its add is refused: the user never chose none.
        @Test func aReplacementThatsRefusedLeavesTheOneBefore() async throws {
            let engine = try await makeEngine()
            server.withState { $0.failingRoutes["POST routines"] = 422 }
            let id = try await engine.store.addRoutine(RoutineFields(name: "Mine"))
            var rules = try shown()
            rules.routines = ["Upper body": id]
            try await engine.store.setRotation(rules)
            await engine.sync()
            #expect(onServer().routines == ["Upper body": push])
            #expect(try shown().routines == ["Upper body": push])
        }

        /// Changed on the web, and pulled, with the editor open: only what's picked in it is sent.
        @Test func oneChangedElsewhereWithTheEditorOpenStays() async throws {
            let engine = try await makeEngine()
            server.withState { $0.rotationRules.routines = ["Upper body": legs] }
            await engine.sync()
            var rules = try shown()
            let choices = [
                RotationRulesCheck.Choice(name: "Upper body", sport: "WeightTraining"),
                RotationRulesCheck.Choice(name: "Leg day", sport: "WeightTraining")
            ]
            func save(_ edits: [String: UUID?]) async throws {
                let picked = RotationRulesCheck.picked(current: rules, edits: edits)
                rules.routines = RotationRulesCheck.routines(choices: choices, current: rules, picked: picked)
                try await engine.setRotation(rules)
                await engine.sync()
            }
            rules.showOnHome = false
            try await save([:])
            #expect(onServer().routines == ["Upper body": legs] && !onServer().showOnHome)
            try await save(["leg day": push])
            #expect(onServer().routines == ["Upper body": legs, "Leg day": push])
            try await save(["upper body": UUID?.none])
            #expect(onServer().routines == ["Leg day": push])
        }

        @Test func todaysAreOfferedTillTheyreDone() throws {
            var today = RotationDayDTO(date: DayKey(date: .now), rotationDay: 1, workouts: ["A", "B"])
            #expect(today.routinesToStart.isEmpty)
            today.routines = [.init(workout: "A", routineID: push, name: "Push"), .init(workout: "B", routineID: legs, name: "Legs")]
            #expect(today.routinesToStart.map(\.name) == ["Push", "Legs"])
            today.done = ["A"]
            #expect(today.routinesToStart.map(\.name) == ["Legs"])
        }

        @Test func aDaysRoutinesAreReadAndKept() throws {
            let json = """
                {"date": "2026-12-22", "rotation_day": 1, "workouts": ["A"], "done": [], "remaining": ["A"], "activities": [],
                 "routines": [{"workout": "A", "routine_id": "\(push.uuidString.lowercased())", "name": "Push day"}]}
                """
            let day = try JSONCoding.makeDecoder().decode(RotationDayDTO.self, from: Data(json.utf8))
            #expect(day.routines == [.init(workout: "A", routineID: push, name: "Push day")])
            #expect(try JSONCoding.makeDecoder().decode(RotationDayDTO.self, from: JSONCoding.makeEncoder().encode(day)) == day)
        }
    }
}

/// Picking the rotation's routines in its editor.
@Suite("Picking the rotation's routines")
struct RotationRoutinePickingTests {
    let one = UUID(), two = UUID()
    let choices = [
        RotationRulesCheck.Choice(name: "Leg day", sport: "WeightTraining"), RotationRulesCheck.Choice(name: "Core", sport: "Workout"),
        RotationRulesCheck.Choice(name: "Gone", sport: nil)
    ]

    @Test func leftAsItWasItsTheSame() {
        let current = RotationRules(days: [], routines: ["LEG  day": one, "Elsewhere": two])
        #expect(RotationRulesCheck.routines(choices: choices, current: current, picked: ["leg day": one]) == current.routines)
        #expect(RotationRulesCheck.routines(choices: choices, current: .none, picked: [:]) == nil)
        #expect(RotationRulesCheck.routines(choices: [], current: current, picked: [:]) == current.routines)  // no presets yet
    }

    @Test func pickedChangedAndTakenOff() {
        let current = RotationRules(days: [], routines: ["Leg day": one])
        let both = RotationRulesCheck.routines(choices: choices, current: current, picked: ["leg day": two, "core": one, "gone": two])
        #expect(both == ["Leg day": two, "Core": one])  // one that's no preset can't have one
        #expect(RotationRulesCheck.routines(choices: choices, current: current, picked: [:]) == [:])
    }

    @Test func aRenameThatLosesTheRoutine() {
        let rules = RotationRules(days: [], routines: ["Leg day": one])
        #expect(rules.losesRoutine(of: "Leg day", presets: ["Legs"]))
        #expect(!rules.losesRoutine(of: "Leg day", presets: ["LEG DAY"]))  // the same name to the server
        #expect(!rules.losesRoutine(of: "Leg day", presets: ["Legs", "Leg day"]))  // another sport's
        #expect(!rules.losesRoutine(of: "Core", presets: []))
    }
}
