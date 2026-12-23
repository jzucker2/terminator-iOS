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
}
