import Foundation

// Exercises, workouts and routines in a pull (`/changes` has them since the server's 0.96.0).
extension SyncEngine {
    func applyTraining(_ changes: ChangesDTO) async throws {
        try Task.checkCancellation()
        try await sendingWhatItQueues { try await store.applyTrainingChanges(changes) }
        if changes.refetchExercises { try await pullChangedExerciseLibrary() }
        if let routines = changes.routines {
            try Task.checkCancellation()
            try await store.applyRoutines(routines)
        }
        if changes.refetchWorkouts { try await pullWorkoutsAgain() }
    }

    /// After a `reset`. Older workouts come as their list scrolls, from the end of this page. The
    /// library is only read once something has needed it: it's large, and many never open it.
    func pullTraining() async throws {
        if try await store.exerciseLibraryVersion() != nil { try await pullExercises() }
        try await pullLatestWorkouts()
        try await pullRoutines()
    }
}

extension Array where Element: Identifiable {
    /// One that moved in a list as its pages were read can be in two: only the later is kept.
    func keepingLast() -> [Element] {
        var seen: Set<Element.ID> = []
        return reversed().filter { seen.insert($0.id).inserted }.reversed()
    }
}
