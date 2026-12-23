import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Added here, its answer lost, then deleted here, while the server won't take the add again and no
/// pull finds it: the delete isn't given up on, and holds nothing else up.
extension StoreSuites.SyncTests {
    private func addThenDeleteUnheard(_ kind: Added, with engine: SyncEngine, failing: [String]) async throws {
        let id = try await add(kind, with: engine.store)
        let route = try #require(Self.route[kind])
        server.withState { $0.lostAnswers = [route] }
        await engine.sync(pull: false)
        try await delete(kind, id, with: engine.store)
        server.withState {
            $0.lostAnswers = []
            $0.failingRoutes = Dictionary(uniqueKeysWithValues: (failing + [route]).map { ($0, 503) })
        }
    }

    @Test(arguments: Added.allCases) func theDeleteWaitsForTheServer(kind: Added) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = (there: onServer(kind), here: try here(kind))
        try await addThenDeleteUnheard(kind, with: engine, failing: ["GET "])
        for _ in 0..<(SyncEngine.Limits().maxAttempts + 2) { await engine.sync(.everything) }
        #expect(try fetch(PendingOperation.self).count == 2)
        #expect(try fetch(SyncIssue.self).isEmpty)  // nothing to tell: it's hidden, as asked

        // Others go meanwhile, and what's set aside isn't tried at every sync.
        let day = try #require(try fetch(CachedDay.self).first?.dayKey)
        try await engine.store.deleteDay(try #require(DayKey(rawValue: day)))
        let tried = server.requests.count
        await engine.sync(pull: false)
        #expect(Array(server.requests.dropFirst(tried)).count == 1)
        #expect(try fetch(PendingOperation.self).count == 2)

        // Tried again once its wait is over, also after a restart.
        let restarted = try await makeEngine()
        server.withState { $0.failingRoutes = [:] }
        clock.advance(by: 3 * 60 * 60)
        #expect(await restarted.sync().outcome == .succeeded)
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(onServer(kind) == before.there)
        await restarted.sync(.everything)
        #expect(try here(kind) == before.here)
    }

    /// Deleted while its last try is under way, or just as that ends, before it's known here.
    @Test(arguments: Added.allCases, [true, false]) func oneDeletedDuringTheLastTryStaysDeleted(
        kind: Added, asItEnds: Bool
    ) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = (there: onServer(kind), here: try here(kind))
        let id = try await add(kind, with: engine.store)
        let route = try #require(Self.route[kind])
        server.withState { $0.lostAnswers = [route] }
        await engine.sync(pull: false)
        server.withState { $0.lostAnswers = []; $0.failingRoutes = [route: 503, "GET ": 503] }
        for _ in 1..<SyncEngine.Limits().maxAttempts { await engine.sync(.everything) }
        let store = engine.store
        if asItEnds {
            // As the engine does on the last failure, with the delete just before it.
            let queued = try #require(try await store.pendingOperations().first)
            #expect(try await store.beginSending(queued.id) != nil)
            try await delete(kind, id, with: store)
            #expect(try await !store.giveUp(queued.id, message: "gave up", error: "503", nextAttemptAt: clock.now()))
            await store.endSending()
        } else {
            let line = try #require(server.requests.last { $0.hasPrefix(route) })
            server.gate.hold(line)
            let last = Task { await engine.sync(.everything) }
            await server.gate.arrival(of: line)
            try await delete(kind, id, with: store)
            server.gate.release(line)
            _ = await last.value
        }
        #expect(try fetch(PendingOperation.self).count == 2 && fetch(SyncIssue.self).isEmpty)
        server.withState { $0.failingRoutes = [:] }
        await engine.sync(.everything)
        #expect(onServer(kind) == before.there)
        await engine.sync(.everything)
        #expect(try here(kind) == before.here && fetch(PendingOperation.self).isEmpty)
    }

    /// With no delete queued it's given up on, and a workout deleted right after goes there too.
    @Test func oneDeletedRightAfterItsGivenUpOnGoesToo() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = onServer(.workout)
        let id = try await add(.workout, with: engine.store)
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await engine.sync(pull: false)
        server.withState { $0.lostAnswers = [] }
        let queued = try #require(try await engine.store.pendingOperations().first)
        #expect(try await engine.store.giveUp(queued.id, message: "gave up", error: "503", nextAttemptAt: clock.now()))
        try await engine.store.deleteWorkout(id)
        await engine.sync()
        #expect(onServer(.workout) == before)
        #expect(try fetch(PendingOperation.self).isEmpty)
    }

    /// The one the server says no to in the end isn't there, so nothing's left to delete.
    @Test func oneRefusedInTheEndGoes() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = try here(.routine)
        let id = try await add(.routine, with: engine.store)
        server.withState { $0.failingRoutes = ["POST routines": 503] }
        await engine.sync(pull: false)
        try await engine.store.deleteRoutine(id)
        for _ in 0..<6 { await engine.sync(.everything) }
        #expect(try fetch(PendingOperation.self).count == 2)
        server.withState { $0.failingRoutes = ["POST routines": 422] }
        await engine.sync(.everything)
        #expect(try fetch(PendingOperation.self).isEmpty && here(.routine) == before)
    }

    /// Older than what a full pull reads, so that never finds it though every read works.
    @Test func aWorkoutPastTheFirstPageStaysDeleted() async throws {
        server.withState { state in
            state.workouts = (1...100).map { ago in
                let day = DayKey(date: .now.addingTimeInterval(-Double(ago) * 86400))
                return WorkoutDTO(id: UUID(), fields: .init(name: "\(ago)", doneOn: day), createdAt: .now)
            }
        }
        let engine = try await makeEngine()
        await engine.sync()
        let old = WorkoutFields(name: "Old", doneOn: DayKey(date: .now.addingTimeInterval(-300 * 86400)))
        let id = try await engine.store.addWorkout(old)
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await engine.sync(pull: false)
        try await engine.store.deleteWorkout(id)
        server.withState { $0.lostAnswers = []; $0.failingRoutes = ["POST workouts": 503] }
        for _ in 0..<7 { await engine.sync(.everything) }
        server.withState { $0.failingRoutes = [:] }
        await engine.sync(.everything)
        while try await engine.loadOlderWorkouts() {}
        #expect(onServer(.workout) == 100)
        #expect(try here(.workout) == 100 && fetch(PendingOperation.self).isEmpty)
    }
}
