import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites.WorkoutSyncTests {
    // MARK: Given up on, though the server had stored it

    /// What's changed here after the add was sent survives reading the server's older copy.
    @Test(arguments: [false, true]) func readingOneGivenUpOnKeepsWhatWasAddedSince(ofActivity: Bool) async throws {
        let engine = try await makeEngine()
        let activity = try #require(server.withState { $0.activities.first }).id
        let first = WorkoutFields(name: "A", doneOn: today, activityID: activity, entries: [try entry("Plank")])
        let id = try await giveUp(on: first, engine) { $0.entries.append(try entry("Push-Up")) }
        // Another field, changed on the web meanwhile, stays.
        server.withState { $0.workouts[0].fields.note = "Web's" }
        if ofActivity {
            try await engine.refreshWorkout(ofActivity: activity)
        } else {
            try await engine.refreshWorkouts()
        }
        #expect(try row("A").fields.entries.map(\.name) == ["Plank", "Push-Up"])
        #expect(try row("A").refusal == nil && row("A").localID == id)
        await engine.sync()
        #expect(onServer().count == 1)
        #expect(onServer()[0].fields.entries.map(\.name) == ["Plank", "Push-Up"] && onServer()[0].fields.note == "Web's")
        #expect(try row("A").syncState == .synced && row("A").fields.note == "Web's")
        #expect(try queued() == 0)
    }

    @Test func readingOneGivenUpOnAndNotChangedTakesTheServers() async throws {
        let engine = try await makeEngine()
        try await giveUp(on: WorkoutFields(name: "A", doneOn: today), engine)
        server.withState { $0.workouts[0].fields.name = "Web's" }
        try await engine.refreshWorkouts()
        #expect(try names() == ["Web's"] && row("Web's").syncState == .synced && queued() == 0)
        #expect(onServer().map(\.fields.name) == ["Web's"])
    }

    /// Two adds, 5 reps then 10, and back to 5 before the second is given up on. Whichever the
    /// server has, or said no to, what's shown here is what it ends with.
    @Test(arguments: [true, false], [0, 1]) func whatsShownWinsAfterTwoAdds(firstRefused: Bool, stored: Int) async throws {
        if firstRefused, stored == 0 { return }  // said no to: it can't be the one stored
        let engine = try await makeEngine()
        func fields(_ reps: Int) throws -> WorkoutFields {
            WorkoutFields(name: "A", doneOn: today, entries: [try entry("Plank", [WorkoutSet(reps: reps)])])
        }
        let sent = [try fields(5), try fields(10)]
        let id = try await engine.store.addWorkout(sent[0])
        if firstRefused {
            server.withState { $0.failingRoutes["POST workouts"] = 422 }
            await engine.sync()
            server.withState { $0.failingRoutes = [:] }
        } else {
            try await giveUpOnTheAdd(engine)
        }
        #expect(try row("A").refusal != nil)
        try await edit(engine, try row("A")) { $0.entries[0].sets = [WorkoutSet(reps: 10)] }
        _ = try await api.send(API.addWorkout(sent[stored], clientID: id))
        try await edit(engine, try row("A")) { $0.entries[0].sets = [WorkoutSet(reps: 5)] }
        try await giveUpOnTheAdd(engine)
        try await engine.refreshWorkouts()
        #expect(try row("A").fields.entries.first?.sets == [WorkoutSet(reps: 5)])
        await engine.sync()
        #expect(onServer().map { $0.fields.entries.first?.sets } == [[WorkoutSet(reps: 5)]])
        #expect(try queued() == 0 && row("A").syncState == .synced)
    }

    /// Only a `422` says it wasn't stored: a proxy's refusal, or an answer that can't be read, doesn't.
    @Test(arguments: [403, 422]) func onlyTheServersNoMeansItWasntStored(status: Int) async throws {
        let engine = try await makeEngine()
        server.withState { $0.failingRoutes["POST workouts"] = status }
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: today))
        await engine.sync()
        #expect(try row("A").refusal != nil)
        #expect(try (row("A").serverData == nil) == (status == 422))
    }

    private func giveUpOnTheAdd(_ engine: SyncEngine) async throws {
        let add = try #require(try await engine.store.pendingOperations().first)
        try await engine.store.fail(add.id, message: "gave up")
    }

    /// Logs one the server stores, whose answer is lost until it's given up on. `later`: a change
    /// made here meanwhile.
    @discardableResult
    private func giveUp(
        on fields: WorkoutFields, _ engine: SyncEngine, later: ((inout WorkoutFields) throws -> Void)? = nil
    ) async throws -> UUID {
        let id = try await engine.store.addWorkout(fields)
        _ = try await api.send(API.addWorkout(fields, clientID: id))
        if let later {
            var edited = fields
            try later(&edited)
            try await engine.store.updateWorkout(id, from: fields, to: edited)
        }
        try await giveUpOnTheAdd(engine)
        #expect(try queued() == 0)
        return id
    }

    // MARK: Reading a day of several pages

    /// One read already is deleted between two pages of the same day: none of the rest is missed,
    /// and the next sync says it's gone.
    @Test func oneDeletedBetweenPagesOfADayDoesntHideAnother() async throws {
        for number in 0..<5 { addOnTheWeb("\(number)", daysAgo: 1) }
        let engine = try await makeEngine(pageSize: 2)
        await engine.sync()
        while try await engine.loadOlderWorkouts() {}
        #expect(try rows().count == 5)

        try await engine.refreshWorkouts()
        let newest = try #require(rows().first).fields.name
        server.withState {
            $0.afterWorkoutsPage = { state in
                state.afterWorkoutsPage = nil  // once
                state.workouts.removeAll { $0.fields.name == newest }
            }
        }
        while try await engine.loadOlderWorkouts() {}
        #expect(try rows().count == 5)
        await engine.sync()
        #expect(try Set(names()) == Set((0..<5).map { "\($0)" }).subtracting([newest]))
    }

    /// It stops, though one is added at every page.
    @Test func aDayThatKeepsMovingIsReadToItsEnd() async throws {
        for number in 0..<5 { addOnTheWeb("\(number)", daysAgo: 1) }
        let engine = try await makeEngine(pageSize: 2)
        try await engine.refreshWorkouts()
        let before = server.requests.count
        server.withState {
            $0.afterWorkoutsPage = { state in
                let fields = WorkoutFields(name: "New", doneOn: state.workouts[0].fields.doneOn)
                state.workouts.append(WorkoutDTO(id: UUID(), fields: fields, createdAt: .now))
            }
        }
        #expect(try await engine.loadOlderWorkouts() == false)
        #expect(server.requests.count - before == 3)
        #expect(try Set(names()).isSuperset(of: (0..<5).map { "\($0)" }))
    }

    /// The list opened again: pages that are all cached already are still gone past.
    @Test func pagesAlreadyCachedDontStopTheReading() async throws {
        for ago in 0..<9 { addOnTheWeb("\(ago)", daysAgo: ago) }
        let engine = try await makeEngine(pageSize: 3)
        try await engine.refreshWorkouts()
        try await engine.loadOlderWorkouts()
        let cached = try rows().count
        #expect(try await engine.refreshWorkouts())
        #expect(try await engine.loadOlderWorkouts())  // more, though this one brought nothing new
        #expect(try rows().count == cached)
        while try await engine.loadOlderWorkouts() {}
        #expect(try rows().count == 9)
    }

    // MARK: Today

    /// 01:00 UTC: already the 2nd there, still the 1st in Los Angeles.
    @Test(arguments: [nil, "Asia/Tokyo", "America/Los_Angeles"], ["Asia/Tokyo", "America/Los_Angeles"])
    func todayIsTheAccountsElseTheServers(own: String?, servers: String) async throws {
        let today = own ?? servers == "Asia/Tokyo" ? "2026-01-02" : "2026-01-01"
        server.withState {
            $0.serverTimeZone = servers
            $0.user.timeZone = own
        }
        let engine = try await makeEngine()
        await engine.sync()
        try await engine.refreshWorkouts()
        let known = try await engine.serverTimeZone()
        #expect(known == (own == nil ? servers : nil))  // not asked for when the account has its own
        let moment = try #require(ServerDate.parse("2026-01-02T01:00:00Z"))
        let last = try #require(DayKey(rawValue: today))
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: last), serverTimeZone: known, now: moment)
        let next = try #require(DayKey(rawValue: today == "2026-01-01" ? "2026-01-02" : "2026-01-03"))
        await #expect(throws: WorkoutRules.Problem.self) {
            try await engine.store.addWorkout(WorkoutFields(doneOn: next), serverTimeZone: known, now: moment)
        }
        await #expect(throws: WorkoutRules.Problem.self) {
            var later = try row("A").fields
            later.doneOn = next
            try await engine.store.updateWorkout(row("A").localID, from: row("A").fields, to: later, serverTimeZone: known, now: moment)
        }
    }

    /// From an activity's page it's asked for once; the list asks again, since it can change. Not
    /// getting it doesn't fail the reading, and keeps what's known.
    @Test func theServersTimeZoneIsReadWithTheWorkouts() async throws {
        server.withState { $0.serverTimeZone = "Asia/Tokyo" }
        let activity = try #require(server.withState { $0.activities.first }).id
        let engine = try await makeEngine()
        server.withState { $0.failingRoutes["GET workouts"] = 503 }
        await engine.sync()  // the account, but not its workouts
        server.withState { $0.failingRoutes = [:] }
        #expect(try await engine.serverTimeZone() == nil)
        try await engine.refreshWorkout(ofActivity: activity)
        #expect(try await engine.serverTimeZone() == "Asia/Tokyo")
        server.withState { $0.serverTimeZone = "Europe/Berlin" }
        try await engine.refreshWorkout(ofActivity: activity)
        #expect(try await engine.serverTimeZone() == "Asia/Tokyo")
        server.withState { $0.failingRoutes["GET home"] = 503 }
        try await engine.refreshWorkouts()
        #expect(try await engine.serverTimeZone() == "Asia/Tokyo")
        server.withState { $0.failingRoutes = [:] }
        try await engine.refreshWorkouts()
        #expect(try await engine.serverTimeZone() == "Europe/Berlin")
    }

    /// A refusal forgets the `/changes` cursor, so the next pull brings everything, but not this:
    /// the list may be open still, and one logged from it needs it. Logging out forgets both.
    @Test(arguments: [422, 503]) func aRefusalKeepsTheServersTimeZone(status: Int) async throws {
        server.withState { $0.serverTimeZone = "Asia/Tokyo" }
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        var limits = SyncEngine.Limits()
        limits.maxAttempts = 1  // given up on at once
        let engine = SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits)
        await engine.sync()
        try await engine.refreshWorkouts()
        let (url, user) = try #require(try await engine.account())
        #expect(engine.cursors.cursor(server: url, user: user) != nil)
        server.withState { $0.failingRoutes["POST workouts"] = status }
        try await engine.store.addWorkout(WorkoutFields(name: "A", doneOn: day(1)))
        await engine.sync(pull: false)
        #expect(try row("A").refusal != nil)
        #expect(engine.cursors.cursor(server: url, user: user) == nil)
        #expect(try await engine.serverTimeZone() == "Asia/Tokyo")
        engine.cursors.forgetAll()
        #expect(try await engine.serverTimeZone() == nil)
    }

    // MARK: Picking exercises

    /// One added here before the library was ever read doesn't stand for it.
    @Test func theLibraryIsReadThoughOneOfTheUsersIsHere() async throws {
        let engine = try await makeEngine()
        server.isOffline = true
        try await engine.addExercise(kind: "exercise", ExerciseFields(name: "Sled push"))
        await #expect(throws: APIError.self) { try await engine.readExerciseLibraryIfMissing() }
        server.isOffline = false
        try await engine.readExerciseLibraryIfMissing()
        let own = ExerciseWords.own
        let builtIn = try ModelContext(container).fetchCount(FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.source != own }))
        #expect(builtIn == FakeTerminatorServer.sampleExercises.count)
        let asked = server.requests.count
        try await engine.readExerciseLibraryIfMissing()  // there now: not asked again
        #expect(server.requests.count == asked)
    }
}
