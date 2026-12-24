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
        if gone.changesEntries { try rewriteEntries(gone.mark) }
        modelContext.delete(row)
    }

    /// Changes entries everywhere: what's queued, what's shown, and the server's copies kept to show again.
    /// `change` returns whether it changed any.
    private func rewriteEntries(_ change: (inout [WorkoutEntry]) -> Bool) throws {
        for queued in try modelContext.fetch(FetchDescriptor<PendingOperation>()) {
            if let changed = queued.operation?.changingEntries(change) { try queued.rewrite(changed) }
        }
        for workout in try modelContext.fetch(FetchDescriptor<CachedWorkout>()) {
            var fields = workout.fields
            if change(&fields.entries) { try workout.show(fields) }
            if var server = workout.server, change(&server.fields.entries) {
                workout.serverData = try JSONCoding.makeEncoder().encode(server)
            }
        }
        for routine in try modelContext.fetch(FetchDescriptor<CachedRoutine>()) {
            var fields = routine.fields
            if change(&fields.entries) { try routine.show(fields) }
            if var server = routine.server, change(&server.fields.entries) {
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
        // Kept with what names it, for when the app opens again: there may have been no row to forget.
        try rewriteEntries { entries in
            var isIn = false
            for index in entries.indices where new.contains(entries[index].exerciseID) && !entries[index].exerciseDeleted {
                entries[index].exerciseDeleted = true
                isIn = true
            }
            return isIn
        }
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
    /// With its entries changed; nil when none was.
    func changingEntries(_ change: (inout [WorkoutEntry]) -> Bool) -> OutboxOperation? {
        switch self {
        case .addWorkout(let id, var fields, let routine):
            change(&fields.entries) ? .addWorkout(localID: id, fields: fields, routineID: routine) : nil
        case .updateWorkout(let id, var edit):
            change(&edit.fields.entries) ? .updateWorkout(localID: id, change: edit) : nil
        case .addRoutine(let id, var fields, let workout):
            change(&fields.entries) ? .addRoutine(localID: id, fields: fields, workoutID: workout) : nil
        case .updateRoutine(let id, var edit):
            change(&edit.fields.entries) ? .updateRoutine(localID: id, change: edit) : nil
        default: nil
        }
    }
}
