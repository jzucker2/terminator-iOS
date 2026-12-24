import Foundation
import SwiftData

extension SyncStore {
    /// Deletes an exercise's row, the only one that ties its local id to the server's. What names it by
    /// the local one gets the server's first: whatever is still queued, and the workouts and routines
    /// shown with a change of their own, for their next edit. One of the user's own is gone for good, so
    /// it's also marked so wherever it's named, as the server does.
    func forget(_ row: CachedExercise) throws {
        let gone = GoneExercise(localID: row.localID, remoteID: row.remoteID, isTheirOwn: row.source == ExerciseWords.own)
        if let remote = row.remoteID, remote != row.localID { forgottenExercises[row.localID] = remote }
        if gone.isTheirOwn { deletedExercises.formUnion([row.localID, row.remoteID].compactMap(\.self)) }
        if gone.changesEntries { try mark(gone) }
        modelContext.delete(row)
    }

    /// Everywhere it's named: what's queued, what's shown, and the server's copies kept to show again.
    private func mark(_ gone: GoneExercise) throws {
        for queued in try modelContext.fetch(FetchDescriptor<PendingOperation>()) {
            if let changed = queued.operation?.without(gone) { try queued.rewrite(changed) }
        }
        for workout in try modelContext.fetch(FetchDescriptor<CachedWorkout>()) {
            var fields = workout.fields
            if gone.mark(&fields.entries) { try workout.show(fields) }
            if var server = workout.server, gone.mark(&server.fields.entries) {
                workout.serverData = try JSONCoding.makeEncoder().encode(server)
            }
        }
        for routine in try modelContext.fetch(FetchDescriptor<CachedRoutine>()) {
            var fields = routine.fields
            if gone.mark(&fields.entries) { try routine.show(fields) }
            if var server = routine.server, gone.mark(&server.fields.entries) {
                routine.serverData = try JSONCoding.makeEncoder().encode(server)
            }
        }
    }

    /// Entries from a form, which may have been opened before an exercise in them was deleted, with what's
    /// known now: those deleted here, and those `current` (what's shown, or what it's copied from) says are.
    /// Either may name one by its local id or the server's.
    func markingDeleted(_ entries: [WorkoutEntry], asIn current: [WorkoutEntry] = []) throws -> [WorkoutEntry] {
        let gone = current.filter(\.exerciseDeleted)
        let known = try deletedExercises.union((gone + entriesToSend(gone)).map(\.exerciseID))
        return try zip(entries, entriesToSend(entries)).map { entry, sent in
            var marked = entry
            if known.contains(entry.exerciseID) || known.contains(sent.exerciseID) { marked.exerciseDeleted = true }
            return marked
        }
    }

    /// What the server's workouts and routines say is deleted, which is for good: the exercise itself may
    /// never have been here, or be here still, till the exercises are read again. One with a change queued
    /// stays till that's answered.
    func learnDeleted(from entries: [WorkoutEntry]) throws {
        let new = Set(entries.filter(\.exerciseDeleted).map(\.exerciseID)).subtracting(deletedExercises)
        guard !new.isEmpty else { return }
        deletedExercises.formUnion(new)
        let own = ExerciseWords.own, synced = SyncState.synced.rawValue
        let rows = try modelContext.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate {
            $0.source == own && $0.syncStateRaw == synced
        }))
        for row in rows where row.remoteID.map(new.contains) ?? false { try forget(row) }
    }

    /// Those of deleted exercises, or whose delete still waits, which goes before anything saved now.
    func deleted(_ entries: [WorkoutEntry]) throws -> [WorkoutEntry] {
        let deleted = SyncState.pendingDelete.rawValue
        let going = try modelContext.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.syncStateRaw == deleted }))
        let ids = Set(going.flatMap { [$0.localID, $0.remoteID].compactMap(\.self) })
        return entries.filter { $0.exerciseDeleted || ids.contains($0.exerciseID) }
    }

    /// Throws, naming them, when any is of a deleted exercise that `had` hasn't: the server takes those only
    /// in the workout or routine that had them, or in a copy of it, and would refuse the whole of this one.
    func checkNoneDeleted(_ entries: [WorkoutEntry], but had: [WorkoutEntry]) throws {
        let kept = Set(try entriesToSend(had).map(\.exerciseID))
        var names: [String] = []
        for entry in try deleted(entriesToSend(entries)) where !kept.contains(entry.exerciseID) && !names.contains(entry.name) {
            names.append(entry.name)
        }
        guard !names.isEmpty else { return }
        let (have, them) = names.count == 1 ? ("has", "it") : ("have", "them")
        throw WorkoutRules.Problem(
            message: "\(names.formatted(.list(type: .and))) \(have) been deleted since. Remove \(them) here, then save."
        )
    }
}

private struct GoneExercise {
    var localID: UUID
    var remoteID: UUID?
    var isTheirOwn: Bool

    var changesEntries: Bool { isTheirOwn || (remoteID != nil && remoteID != localID) }

    /// Whether it was in any.
    func mark(_ entries: inout [WorkoutEntry]) -> Bool {
        var isIn = false
        for index in entries.indices where [localID, remoteID].contains(entries[index].exerciseID) {
            entries[index].exerciseID = remoteID ?? localID
            if isTheirOwn { entries[index].exerciseDeleted = true }
            isIn = true
        }
        return isIn
    }
}

private extension OutboxOperation {
    /// With the exercise as it's to be named now; nil when it isn't in this one.
    func without(_ gone: GoneExercise) -> OutboxOperation? {
        switch self {
        case .addWorkout(let id, var fields, let routine):
            gone.mark(&fields.entries) ? .addWorkout(localID: id, fields: fields, routineID: routine) : nil
        case .updateWorkout(let id, var change):
            gone.mark(&change.fields.entries) ? .updateWorkout(localID: id, change: change) : nil
        case .addRoutine(let id, var fields, let workout):
            gone.mark(&fields.entries) ? .addRoutine(localID: id, fields: fields, workoutID: workout) : nil
        case .updateRoutine(let id, var change):
            gone.mark(&change.fields.entries) ? .updateRoutine(localID: id, change: change) : nil
        default: nil
        }
    }
}
