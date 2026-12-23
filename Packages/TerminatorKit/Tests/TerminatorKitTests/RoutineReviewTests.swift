import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// What its review found: a workout from a routine, or the other way, when the server has another by then.
extension StoreSuites.RoutineSyncTests {
    private func workout() throws -> CachedWorkout {
        try #require(try ModelContext(container).fetch(CachedWorkout.latestFirst).first)
    }
    private func onServersWorkouts() -> [WorkoutDTO] { server.withState { $0.workouts } }

    /// Logs one from a routine with a deleted exercise, which is taken out of it on the web before
    /// it's sent: the copy can't be made what was logged.
    private func logOneTheServerCantStore() async throws -> (engine: SyncEngine, logged: WorkoutFields) {
        let id = UUID(), sled = deletedExercise(), plank = try entry("Plank")
        server.withState {
            $0.workouts = []
            $0.routines = [RoutineDTO(id: id, fields: .init(name: "Sleds", entries: [sled, plank]))]
        }
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        await engine.sync()
        var logged = WorkoutFields(name: "Mine", doneOn: today, note: "Hard", entries: [sled, plank])
        logged.entries[1].sets = [WorkoutSet(reps: 99)]
        try await engine.store.addWorkout(logged, fromRoutine: id)
        server.withState { $0.routines[0].fields.entries = [plank] }
        await engine.sync()
        return (engine, logged)
    }

    /// Not undone to the routine's sets, and no later sync does that either.
    @Test func whatWasLoggedStaysWhenTheCopyCantBeMadeIt() async throws {
        let (engine, logged) = try await logOneTheServerCantStore()
        for pull in [SyncEngine.Pull.changes, .everything] {
            let row = try workout()
            #expect(row.refusal != nil && row.fields.name == "Mine" && row.fields.note == "Hard")
            #expect(row.fields.entries.map(\.sets) == logged.entries.map(\.sets))
            #expect(try queued() == 0 && issues().count == 1)
            await engine.sync(pull)
        }
        #expect(try await engine.store.unsentCount() == 1)  // logging out says it would be lost
        #expect(onServersWorkouts().count == 1)
        // The server's changes don't replace it, nor does its deletion there take it.
        server.withState { $0.workouts[0].fields.note = "There" }
        await engine.sync()
        #expect(try workout().fields.note == "Hard")
        server.withState { $0.workouts = [] }
        await engine.sync()
        #expect(try workout().fields.name == "Mine")
    }

    /// `isThere`: the copy still is, or it was deleted on the web meanwhile.
    @Test(arguments: [true, false]) func putRightItsStoredOnce(isThere: Bool) async throws {
        let (engine, _) = try await logOneTheServerCantStore()
        if !isThere { server.withState { $0.workouts = [] } }
        let row = try workout()
        var fields = row.fields
        fields.entries.removeFirst()
        try await engine.store.updateWorkout(row.localID, from: row.fields, to: fields)
        await engine.sync()
        #expect(try workout().refusal == nil && workout().syncState == .synced && queued() == 0)
        #expect(onServersWorkouts().map(\.fields.entries.count) == [1])
        #expect(onServersWorkouts().first?.fields.entries.first?.sets == [WorkoutSet(reps: 99)])
        #expect(onServersWorkouts().first?.fields.note == "Hard")
    }

    /// The copy was deleted on the web, so it's added again, with another id there: its answer is
    /// lost, and a sync brings it before the next try.
    @Test(arguments: [true, false]) func addedAgainWithItsAnswerLostItsStillOne(givenUpOn: Bool) async throws {
        let (engine, _) = try await logOneTheServerCantStore()
        server.withState { $0.workouts = [] }
        await engine.sync()
        let row = try workout()
        var fields = row.fields
        fields.entries.removeFirst()
        try await engine.store.updateWorkout(row.localID, from: row.fields, to: fields)
        _ = try await api.send(API.addWorkout(fields, clientID: row.localID))
        server.withState { $0.failingRoutes["POST workouts"] = 503 }
        if givenUpOn {
            server.withState { $0.failingRoutes["GET workouts"] = 503 }  // or it would be found
            for _ in 0..<5 { await engine.sync(.everything) }
        } else {
            await engine.sync()
        }
        func all() throws -> [CachedWorkout] { try ModelContext(container).fetch(FetchDescriptor<CachedWorkout>()) }
        #expect(try all().map(\.localID) == [row.localID])
        #expect(try workout().fields.entries.first?.sets == [WorkoutSet(reps: 99)])
        server.withState { $0.failingRoutes = [:] }
        if givenUpOn {
            #expect(try workout().refusal != nil)
            var again = try workout().fields
            again.note = "Again"
            try await engine.store.updateWorkout(row.localID, from: try workout().fields, to: again)
        }
        await engine.sync(.everything)
        await engine.sync()
        #expect(try all().map(\.remoteID) == onServersWorkouts().map(\.id) && all().count == 1)
        #expect(try workout().refusal == nil && queued() == 0)
    }

    @Test(arguments: [true, false]) func orDeletedItGoesThereToo(refused: Bool) async throws {
        let (engine, _) = try await logOneTheServerCantStore()
        if refused { server.withState { $0.failingRoutes["DELETE workouts"] = 422 } }
        try await engine.store.deleteWorkout(try workout().localID)
        await engine.sync()
        #expect(onServersWorkouts().count == (refused ? 1 : 0))
        let rows = try ModelContext(container).fetch(CachedWorkout.latestFirst)
        #expect(rows.map(\.fields.entries.count) == (refused ? [1] : []))  // the server's again
    }

    /// Refused for its activity, then detached from it: still copied from its routine, as only
    /// that can bring in the deleted exercise.
    @Test func triedAgainItsStillCopiedFromItsRoutine() async throws {
        let id = UUID(), sled = deletedExercise()
        server.withState {
            $0.workouts = []
            $0.routines = [RoutineDTO(id: id, fields: .init(name: "Sleds", entries: [sled]))]
        }
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        await engine.sync()
        var logged = sled
        logged.sets = [WorkoutSet(reps: 9)]
        try await engine.store.addWorkout(
            WorkoutFields(name: "Mine", doneOn: today, activityID: UUID(), entries: [logged]), fromRoutine: id
        )
        await engine.sync()
        let row = try workout()
        #expect(row.refusal != nil && onServersWorkouts().isEmpty)
        var fields = row.fields
        fields.activityID = nil
        try await engine.store.updateWorkout(row.localID, from: row.fields, to: fields)
        await engine.sync()
        #expect(try workout().refusal == nil)
        #expect(onServersWorkouts().map(\.fields.entries.first?.sets) == [[WorkoutSet(reps: 9)]])
    }

    /// The server checks the workout it copies, not what it was shortened to here.
    @Test(arguments: [(20, 50, true), (21, 1, false), (1, 51, false)]) func oneTooLongToCopyIsSaidAtOnce(
        sets: Int, exercises: Int, isTaken: Bool
    ) async throws {
        var long = deletedExercise()
        long.sets = Array(repeating: WorkoutSet(reps: 1), count: sets)
        let entries = [long] + Array(repeating: try entry("Plank"), count: exercises - 1)
        server.withState { $0.workouts = [WorkoutDTO(id: UUID(), fields: .init(doneOn: today, entries: entries), createdAt: .now)] }
        let engine = try await makeEngine()
        try await engine.refreshExercises()
        await engine.sync()
        let cached = try workout()
        var short = long
        short.sets = [WorkoutSet(reps: 1)]
        func save(_ entries: [WorkoutEntry]) async throws {
            try await engine.store.addRoutine(RoutineFields(name: "Short", entries: entries), fromWorkout: cached.localID)
        }
        if isTaken { try await save([short]) } else { await #expect(throws: WorkoutRules.Problem.self) { try await save([short]) } }
        #expect(try queued() == (isTaken ? 2 : 0))
        try await save([entry("Plank")])  // without the deleted one it isn't copied, so it's fine
        await engine.sync()
        #expect(try issues().isEmpty)
    }
}
