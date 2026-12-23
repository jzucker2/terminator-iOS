import Foundation

// Routines: kept up to date by each sync (`/changes` has them whole when any changed), and changed
// through the outbox.
extension SyncEngine {
    /// `fromWorkout`: the local id of the workout it's saved from.
    @discardableResult
    public func addRoutine(_ fields: RoutineFields, localID: UUID = UUID(), fromWorkout workoutID: UUID? = nil) async throws -> UUID {
        let id = try await store.addRoutine(fields, localID: localID, fromWorkout: workoutID)
        kick()
        return id
    }

    /// `old`: what the form opened with, so only what was edited in it changes.
    public func updateRoutine(_ localID: UUID, from old: RoutineFields, to new: RoutineFields) async throws {
        try await store.updateRoutine(localID, from: old, to: new)
        kick()
    }

    public func deleteRoutine(_ localID: UUID) async throws {
        try await store.deleteRoutine(localID)
        kick()
    }

    /// Reads them all: there are at most a hundred of the user's, and a few built in.
    public func refreshRoutines() async throws { try await startRead(.routines).value }

    /// For a screen that opens before a sync has brought them: there are always some built in.
    public func readRoutinesIfMissing() async throws {
        if try await !store.hasRoutines() { try await refreshRoutines() }
    }

    func pullRoutines() async throws {
        let items = try await api.send(API.routines()).items
        try Task.checkCancellation()
        try await store.applyRoutines(items)
    }

    func sendRoutine(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addRoutine(localID, fields, workout):
            let sent = try await store.routineToSend(fields)
            var workoutID: UUID?
            if let workout { workoutID = try await store.workoutRemoteID(workout) }
            return .routineSaved(
                localID: localID, try await api.send(API.addRoutine(sent, workoutID: workoutID, clientID: localID))
            )
        case let .updateRoutine(localID, change):
            guard let remote = try await store.routineRemoteID(localID) else { return .skipped }
            var sent = change
            sent.fields = try await store.routineToSend(change.fields)
            return .routineSaved(localID: localID, try await api.send(API.updateRoutine(remote, sent)))
        case let .deleteRoutine(localID):
            if let remote = try await store.routineRemoteID(localID) {
                do { _ = try await api.send(API.deleteRoutine(remote)) } catch APIError.http(status: 404, _) {}
            }
            return .routineDeleted(localID: localID)
        default:
            return .skipped  // not a routine: `send` passes only these here
        }
    }
}
