import Foundation
import TerminatorKit

// Workouts (the server's 0.92.0): read as their screen or an activity's page opens, changed offline first.
extension AppModel {
    /// Reads the latest; returns whether there are older ones to read.
    func refreshWorkouts() async throws -> Bool {
        try await engine?.refreshWorkouts() ?? false
    }

    func loadOlderWorkouts() async throws -> Bool {
        try await engine?.loadOlderWorkouts() ?? false
    }

    /// Quietly: the page shows what's cached when it can't be read.
    func loadWorkout(ofActivity id: UUID) async {
        guard phase == .loggedIn, !isOffline else { return }
        try? await engine?.refreshWorkout(ofActivity: id)
    }

    /// `localID`: the form's, the same each time it saves, so it's added once. `fromRoutine`: the
    /// local id of the routine it was filled in from.
    func addWorkout(_ fields: WorkoutFields, localID: UUID, fromRoutine routineID: UUID?) async throws {
        try await engine?.addWorkout(fields, localID: localID, fromRoutine: routineID)
    }

    /// `old`: what the form opened with.
    func updateWorkout(_ localID: UUID, from old: WorkoutFields, to new: WorkoutFields) async throws {
        try await engine?.updateWorkout(localID, from: old, to: new)
    }

    /// Where a workout's day is: the account's time zone, or the server's without one (nil: not
    /// known yet).
    func workoutTimeZone(_ profile: CachedProfile?) -> String? {
        guard let profile else { return nil }
        return profile.ownTimeZone ?? serverURL.flatMap { engine?.serverTimeZone(server: $0, user: profile.userID) }
    }

    /// How many the server refused, kept only on this phone: logging out would lose them.
    func refusedWorkouts() async -> Int {
        (try? await engine?.store.refusedWorkoutCount()) ?? 0
    }

    func deleteWorkout(_ localID: UUID) async throws {
        try await engine?.deleteWorkout(localID)
    }
}
