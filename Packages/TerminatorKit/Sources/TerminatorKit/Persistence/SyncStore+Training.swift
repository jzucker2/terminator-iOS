import Foundation
import SwiftData

extension SyncStore {
    /// The exercises and workouts in a `/changes` answer: what was deleted, then what changed. As
    /// for activities (``applyChanges(_:)``), one with a change still queued keeps it.
    public func applyTrainingChanges(_ changes: ChangesDTO) throws {
        let exercises = Set(changes.deleted.exercises), workouts = Set(changes.deleted.workouts)
        if !exercises.isEmpty {
            for row in try modelContext.fetch(FetchDescriptor<CachedExercise>()) where row.syncState == .synced {
                if let id = row.remoteID, exercises.contains(id) { modelContext.delete(row) }
            }
        }
        if !workouts.isEmpty {
            for row in try modelContext.fetch(FetchDescriptor<CachedWorkout>()) where row.syncState == .synced {
                if let id = row.remoteID, workouts.contains(id) { modelContext.delete(row) }
            }
        }
        if !changes.exercises.isEmpty { _ = try storeExercises(changes.exercises) }
        if !changes.workouts.isEmpty { _ = try storeWorkouts(changes.workouts) }
        try modelContext.save()
    }

    /// The change queued last of all, when it's one of these and isn't being sent: the only one a new
    /// change can be merged with. Merged, it moves to the end, and one with others after it would then
    /// be sent after them: after the delete of an exercise in it, say, and be refused.
    func newestOperation(withPrefix prefix: String) throws -> PendingOperation? {
        var newest = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        newest.fetchLimit = 1
        return try modelContext.fetch(newest).first { $0.entityKey.starts(with: prefix) && $0.id != sending }
    }

    /// When the last add still queued that the server copies from this workout or routine was queued.
    /// It copies what it has by then, so what was changed before that must reach it first.
    func lastCopy(of localID: UUID) throws -> Date? {
        try modelContext.fetch(FetchDescriptor<PendingOperation>())
            .filter { $0.operation?.source == localID }.map(\.createdAt).max()
    }
}

extension PendingOperation {
    /// Made to do something else of the same kind, in its place.
    func rewrite(_ operation: OutboxOperation) throws { payload = try JSONCoding.makeEncoder().encode(operation) }
}
