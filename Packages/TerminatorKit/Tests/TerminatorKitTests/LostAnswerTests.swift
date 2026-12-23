import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Something added here, stored by the server without the app knowing, then deleted here: it goes
/// there too, or the next pull would bring it back.
extension StoreSuites.SyncTests {
    enum Added: CaseIterable { case measurement, injury, checkIn, exercise, workout, routine }
    enum Lost: CaseIterable {
        /// The connection dropped; the server failed after storing it; the app was stopped meanwhile.
        case connection, failure, stopped
    }

    private static let route: [Added: String] = [
        .measurement: "POST apple-health/measurements", .injury: "POST injuries", .checkIn: "POST injuries/",
        .exercise: "POST exercises", .workout: "POST workouts", .routine: "POST routines"
    ]

    private func add(_ kind: Added, with store: SyncStore) async throws -> UUID {
        let today = DayKey(date: .now)
        switch kind {
        case .measurement:
            return try await store.addMeasurement(.init(kind: .waist, value: 80, unit: "cm", measuredAt: clock.now()), now: clock.now())
        case .injury:
            return try await store.addInjury(InjuryFields(name: "Blister", startedOn: today))
        case .checkIn:
            let calf = try #require(try fetch(CachedInjury.self).first { $0.name == "Sore calf" })
            return try await store.checkIn(calf.localID, CheckInFields(checkedOn: today, pain: 1))
        case .exercise:
            return try await store.addExercise(kind: "exercise", ExerciseFields(name: "Sled"))
        case .workout:
            return try await store.addWorkout(WorkoutFields(name: "Mine", doneOn: DayKey(date: .now.addingTimeInterval(-86400))))
        case .routine:
            return try await store.addRoutine(RoutineFields(name: "Mine"))
        }
    }

    private func delete(_ kind: Added, _ id: UUID, with store: SyncStore) async throws {
        switch kind {
        case .measurement: try await store.deleteMeasurement(localID: id)
        case .injury: try await store.deleteInjury(id)
        case .checkIn: try await store.deleteCheckIn(id)
        case .exercise: try await store.deleteExercise(id)
        case .workout: try await store.deleteWorkout(id)
        case .routine: try await store.deleteRoutine(id)
        }
    }

    private func onServer(_ kind: Added) -> Int {
        server.withState { state in
            switch kind {
            case .measurement: state.measurements.count
            case .injury: state.injuries.count
            case .checkIn: state.injuries.map { $0.checkIns?.count ?? 0 }.reduce(0, +)
            case .exercise: state.exercises.theirs.count
            case .workout: state.workouts.count
            case .routine: state.routines.count
            }
        }
    }

    private func here(_ kind: Added) throws -> Int {
        switch kind {
        case .measurement: try fetch(CachedMeasurement.self).count
        case .injury: try fetch(CachedInjury.self).count
        case .checkIn: try fetch(CachedCheckIn.self).count
        case .exercise: try fetch(CachedExercise.self).count
        case .workout: try fetch(CachedWorkout.self).count
        case .routine: try fetch(CachedRoutine.self).count
        }
    }

    @Test(arguments: Added.allCases, Lost.allCases) func oneDeletedAfterItsAnswerWasLostStaysDeleted(kind: Added, lost: Lost) async throws {
        var engine = try await makeEngine()
        await engine.sync()
        let before = (there: onServer(kind), here: try here(kind))
        let id = try await add(kind, with: engine.store)
        let route = try #require(Self.route[kind])
        server.withState { $0.lostAnswers = [route] }
        await engine.sync(pull: false)
        #expect(onServer(kind) == before.there + 1)
        switch lost {
        case .connection:
            break
        case .failure:
            server.withState { $0.lostAnswers = []; $0.failingRoutes[route] = 503 }
            await engine.sync(pull: false)
        case .stopped:
            engine = try await makeEngine()
        }
        try await delete(kind, id, with: engine.store)
        #expect(try fetch(PendingOperation.self).count == 2)  // the add again, for its id, then the delete
        server.withState { $0.lostAnswers = []; $0.failingRoutes = [:] }
        #expect(await engine.sync().outcome == .succeeded)
        await engine.sync(.everything)
        #expect(onServer(kind) == before.there)
        #expect(try here(kind) == before.here)
        #expect(try fetch(PendingOperation.self).isEmpty && fetch(SyncIssue.self).isEmpty)
    }

    /// Tried with no connection, it can't be there: nothing's sent, as for one not tried.
    @Test(arguments: Added.allCases) func oneThatNeverArrivedJustGoes(kind: Added) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = try here(kind)
        server.isOffline = true
        let id = try await add(kind, with: engine.store)
        await engine.sync()
        try await delete(kind, id, with: engine.store)
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(try here(kind) == before)
    }

    /// An earlier try may have, though the last one didn't.
    @Test func offlineAfterALostAnswerItMayStillBeThere() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = onServer(.routine)
        let id = try await add(.routine, with: engine.store)
        server.withState { $0.lostAnswers = ["POST routines"] }
        await engine.sync(pull: false)
        server.isOffline = true
        await engine.sync(pull: false)
        try await engine.store.deleteRoutine(id)
        server.withState { $0.lostAnswers = []; $0.isOffline = false }
        await engine.sync()
        #expect(onServer(.routine) == before)
    }

    /// Kept with why once given up on, nothing queued; `again`: saved once more before it's deleted.
    @Test(arguments: [true, false]) func aWorkoutGivenUpOnThenDeletedGoesThereToo(again: Bool) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let before = onServer(.workout)
        let id = try await add(.workout, with: engine.store)
        server.withState { $0.lostAnswers = ["POST workouts"] }
        await engine.sync(pull: false)
        server.withState { $0.lostAnswers = []; $0.failingRoutes["POST workouts"] = 503 }
        for _ in 0..<5 { await engine.sync(.everything) }
        let row = try #require(try fetch(CachedWorkout.self).first { $0.localID == id })
        #expect(row.refusal != nil || row.remoteID != nil)
        if again {
            var fields = row.fields
            fields.note = "Again"
            try await engine.store.updateWorkout(id, from: row.fields, to: fields)
        }
        try await engine.store.deleteWorkout(id)
        server.withState { $0.failingRoutes = [:] }
        await engine.sync()
        await engine.sync(.everything)
        #expect(onServer(.workout) == before)
        #expect(try !fetch(CachedWorkout.self).contains { $0.localID == id } && fetch(PendingOperation.self).isEmpty)
    }

    /// One the server said no to isn't there: nothing's asked of it.
    @Test func aRefusedWorkoutThenDeletedJustGoes() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.withState { $0.failingRoutes["POST workouts"] = 422 }
        let id = try await add(.workout, with: engine.store)
        await engine.sync()
        try await engine.store.deleteWorkout(id)
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(try !fetch(CachedWorkout.self).contains { $0.localID == id })
    }
}

@Suite("Whether a request reached the server")
struct NeverArrivedTests {
    /// Only when it's certain can a change's add be dropped as never sent.
    @Test(arguments: [
        (URLError.Code.notConnectedToInternet, true), (.cannotConnectToHost, true), (.cannotFindHost, true),
        (.dnsLookupFailed, true), (.dataNotAllowed, true), (.internationalRoamingOff, true), (.secureConnectionFailed, true),
        (.timedOut, false), (.networkConnectionLost, false)
    ])
    func whetherItReachedTheServer(code: URLError.Code, neverArrived: Bool) {
        let error = APIError(urlError: URLError(code))
        #expect(error.neverArrived == neverArrived)
        #expect(error.isOffline && error.isRetryable)  // offline to the user, either way
    }
}
