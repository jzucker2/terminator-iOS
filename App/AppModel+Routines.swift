import Foundation
import TerminatorKit

// Routines (the server's 0.94.0): brought by each sync, changed offline first. And what workouts add
// up to (its 0.93.0), read as it shows.
extension AppModel {
    func refreshRoutines() async throws { try await engine?.refreshRoutines() }

    /// For their screen as it opens: only what a sync hasn't brought yet.
    func readRoutinesIfMissing() async throws { try await engine?.readRoutinesIfMissing() }

    /// Quietly, for a screen that only offers them: it goes without when they can't be read.
    /// `again`: also when a sync has brought them, for one that isn't among them.
    func loadRoutines(again: Bool = false) async {
        guard phase == .loggedIn, !isOffline else { return }
        if again { try? await engine?.refreshRoutines() } else { try? await engine?.readRoutinesIfMissing() }
    }

    /// `localID`: the form's, the same each time it saves, so it's added once. `fromWorkout`: the
    /// local id of the workout it's saved from.
    func addRoutine(_ fields: RoutineFields, localID: UUID, fromWorkout workoutID: UUID?) async throws {
        try await engine?.addRoutine(fields, localID: localID, fromWorkout: workoutID)
    }

    /// `old`: what the form opened with.
    func updateRoutine(_ localID: UUID, from old: RoutineFields, to new: RoutineFields) async throws {
        try await engine?.updateRoutine(localID, from: old, to: new)
    }

    func deleteRoutine(_ localID: UUID) async throws { try await engine?.deleteRoutine(localID) }

    /// Online only, and not kept: they sum every workout, not just the cached ones.
    func workoutTotals(period: ActivityTotalsDTO.Period, first: DayKey?, muscle: String?) async throws -> WorkoutTotalsDTO {
        try await api.send(API.workoutTotals(period: period, first: first, muscle: muscle))
    }

    /// Quietly: an exercise's page goes without it.
    func exerciseProgress(_ remoteID: UUID) async -> ExerciseProgressDTO? {
        guard phase == .loggedIn, !isOffline else { return nil }
        return try? await api.send(API.exerciseProgress(remoteID))
    }
}
