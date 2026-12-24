import Foundation
import SwiftData

extension SyncStore {
    /// Deletes an exercise's row, the only one that ties its local id to the server's. What names it by
    /// the local one gets the server's first: whatever is still queued, and the workouts and routines
    /// shown with a change of their own, for their next edit.
    func forget(_ row: CachedExercise) throws {
        if let remote = row.remoteID, remote != row.localID {
            forgottenExercises[row.localID] = remote
            try name(row.localID, as: remote)
        }
        modelContext.delete(row)
    }

    private func name(_ local: UUID, as remote: UUID) throws {
        for queued in try modelContext.fetch(FetchDescriptor<PendingOperation>()) {
            if let renamed = queued.operation?.naming(local, as: remote) { try queued.rewrite(renamed) }
        }
        let synced = SyncState.synced.rawValue
        for row in try modelContext.fetch(FetchDescriptor<CachedWorkout>(predicate: #Predicate { $0.syncStateRaw != synced })) {
            var fields = row.fields
            if fields.entries.name(local, as: remote) { try row.show(fields) }
        }
        for row in try modelContext.fetch(FetchDescriptor<CachedRoutine>(predicate: #Predicate { $0.syncStateRaw != synced })) {
            var fields = row.fields
            if fields.entries.name(local, as: remote) { try row.show(fields) }
        }
    }
}

private extension OutboxOperation {
    /// With the exercise by its server's id; nil when it isn't in this one.
    func naming(_ local: UUID, as remote: UUID) -> OutboxOperation? {
        switch self {
        case .addWorkout(let id, var fields, let routine):
            fields.entries.name(local, as: remote) ? .addWorkout(localID: id, fields: fields, routineID: routine) : nil
        case .updateWorkout(let id, var change):
            change.fields.entries.name(local, as: remote) ? .updateWorkout(localID: id, change: change) : nil
        case .addRoutine(let id, var fields, let workout):
            fields.entries.name(local, as: remote) ? .addRoutine(localID: id, fields: fields, workoutID: workout) : nil
        case .updateRoutine(let id, var change):
            change.fields.entries.name(local, as: remote) ? .updateRoutine(localID: id, change: change) : nil
        default: nil
        }
    }
}

private extension [WorkoutEntry] {
    /// Whether any was.
    mutating func name(_ local: UUID, as remote: UUID) -> Bool {
        var isNamed = false
        for index in indices where self[index].exerciseID == local {
            self[index].exerciseID = remote
            isNamed = true
        }
        return isNamed
    }
}
