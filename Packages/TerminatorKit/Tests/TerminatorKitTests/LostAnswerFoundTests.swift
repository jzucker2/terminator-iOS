import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Something added here whose answer was lost, once a pull has found it: its add is done, so
/// nothing that comes of trying that again can touch it.
extension StoreSuites.SyncTests {
    /// Adds one that the server stores, unheard, and can't be asked to add again.
    private func addUnheard(_ kind: Added, with engine: SyncEngine) async throws -> UUID {
        let id = try await add(kind, with: engine.store)
        let route = try #require(Self.route[kind])
        server.withState { $0.lostAnswers = [route] }
        await engine.sync(pull: false)
        server.withState { $0.lostAnswers = []; $0.failingRoutes[route] = 503 }
        return id
    }

    private func adds(_ kind: Added) -> Int {
        server.requests.count { request in Self.route[kind].map { request.hasPrefix($0) } ?? false }
    }

    @Test(arguments: Added.allCases, [true, false]) func aDeleteDoesntWaitForAnAddThatKeepsFailing(
        kind: Added, foundFirst: Bool
    ) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        if kind == .exercise { try await engine.refreshExercises() }  // the library, as its screen reads it
        let before = (there: onServer(kind), here: try here(kind))
        let id = try await addUnheard(kind, with: engine)
        if foundFirst {
            await engine.sync(.everything)
            #expect(try fetch(PendingOperation.self).isEmpty)
            #expect(try here(kind) == before.here + 1)
        }
        try await delete(kind, id, with: engine.store)
        for _ in 0..<6 { await engine.sync(.everything) }  // more than it's tried
        #expect(onServer(kind) == before.there)
        #expect(try here(kind) == before.here)
        #expect(try fetch(PendingOperation.self).isEmpty && fetch(SyncIssue.self).isEmpty)
    }

    /// Found, then deleted on the web and here: it isn't made again to be deleted.
    @Test(arguments: Added.allCases) func oneDeletedThereTooIsntMadeAgain(kind: Added) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        if kind == .exercise { try await engine.refreshExercises() }
        let old = server.withState { ($0.measurements, $0.injuries, $0.exercises.theirs, $0.workouts, $0.routines) }
        let before = (there: onServer(kind), here: try here(kind))
        let id = try await addUnheard(kind, with: engine)
        await engine.sync(.everything)
        server.withState {
            ($0.measurements, $0.injuries, $0.exercises.theirs, $0.workouts, $0.routines) = old
            $0.failingRoutes = [:]
        }
        let sent = adds(kind)
        try await delete(kind, id, with: engine.store)
        await engine.sync()
        await engine.sync(.everything)
        #expect(adds(kind) == sent)
        #expect(onServer(kind) == before.there)
        #expect(try here(kind) == before.here && fetch(PendingOperation.self).isEmpty)
    }

    /// Being sent again as a list finds the first, which is deleted on the web just then: the add
    /// makes another, and that's the one to delete.
    @Test func aMeasurementMadeAgainAsItsDeletedGoesToo() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = server.withState { $0.measurements }
        let id = try await addUnheard(.measurement, with: engine)
        server.withState { $0.failingRoutes = [:] }
        server.gate.hold("POST apple-health/measurements")
        let sending = Task { await engine.sync(.everything) }
        await server.gate.arrival(of: "POST apple-health/measurements")
        try await engine.store.applyMeasurements(server.withState { $0.measurements }, complete: true)
        #expect(try fetch(PendingOperation.self).count == 1)  // being sent, so it stays
        server.withState { $0.measurements = before }
        try await engine.store.deleteMeasurement(localID: id)
        server.gate.release("POST apple-health/measurements")
        _ = await sending.value
        await engine.sync()
        #expect(server.withState { $0.measurements.map(\.id) } == before.map(\.id))
        #expect(try fetch(CachedMeasurement.self).count == before.count)
    }

    /// What was changed here since still shows, and is sent.
    @Test func aChangeMadeSinceIsSentWithoutTheAdd() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let today = DayKey(date: .now)
        let injury = try await addUnheard(.injury, with: engine)
        let routine = try await engine.store.addRoutine(RoutineFields(name: "Mine"))
        try await engine.store.updateInjury(injury, InjuryFields(name: "Big blister", startedOn: today))
        await engine.sync()
        let row = try #require(try fetch(CachedInjury.self).first { $0.localID == injury })
        #expect(row.name == "Big blister" && row.syncState == .pendingUpdate)
        await engine.sync()
        #expect(server.withState { $0.injuries.map(\.name) }.contains("Big blister"))
        #expect(try fetch(CachedInjury.self).first { $0.localID == injury }?.syncState == .synced)
        #expect(try fetch(CachedRoutine.self).first { $0.localID == routine }?.syncState == .synced)  // no longer held up
        #expect(try fetch(PendingOperation.self).isEmpty && fetch(SyncIssue.self).isEmpty)
    }

    /// Left alone, the app tries again by itself: that reads what changed too, so an add that keeps
    /// failing is found before it's given up on.
    @Test(.timeLimit(.minutes(1))) func tryingAgainByItselfPullsToo() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        var limits = SyncEngine.Limits()
        limits.retryWaits = [0.01]
        let quick = SyncEngine(api: api, store: engine.store, limits: limits, cursors: .inMemory())
        server.withState { $0.failingRoutes["POST routines"] = 503 }
        try await engine.store.addRoutine(RoutineFields(name: "Mine"))
        server.gate.hold("GET changes")
        await quick.sync(pull: false)
        await server.gate.arrival(of: "GET changes")
        server.gate.release("GET changes")
        await quick.cancelSyncs()
    }

    /// Added again after its copy was deleted on the web, unheard, then deleted here.
    @Test(arguments: [true, false]) func aWorkoutAddedAgainThenDeletedGoesToo(found: Bool) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = (there: onServer(.workout), here: try here(.workout))
        let id = try await add(.workout, with: engine.store)
        let context = ModelContext(container)
        let row = try #require(try context.fetch(FetchDescriptor<CachedWorkout>()).first { $0.localID == id })
        row.remoteID = UUID()  // the one that was deleted
        try context.save()
        let again = SyncEngine(api: api, store: await SyncStore.make(container: container), now: clock.now)
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await again.sync(pull: false)
        try await again.store.deleteWorkout(id)
        server.withState { $0.lostAnswers = []; $0.failingRoutes = found ? ["POST workouts": 503] : [:] }
        for _ in 0..<3 {
            await again.sync(.everything)
            #expect(try here(.workout) <= before.here + 1)  // never a second one beside it
        }
        #expect(onServer(.workout) == before.there)
        #expect(try here(.workout) == before.here && fetch(PendingOperation.self).isEmpty)
    }
}
