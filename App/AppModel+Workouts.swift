import Foundation
import TerminatorKit

// Workouts (the server's 0.92.0): each sync brings the latest and what changed, and
// older ones are read as their list scrolls. Changed offline first.
extension AppModel {
    /// For their screen as it opens: reads only what a sync hasn't brought yet.
    func readWorkoutsIfMissing() async throws -> Bool {
        try await engine?.readWorkoutsIfMissing() ?? false
    }

    /// Has `look` look at what's cached, and again once the workouts are first read. Quietly: when they
    /// can't be, there's only less to see.
    func lookAtWorkouts(_ look: @MainActor @Sendable () async -> Void) async {
        guard let engine else { return await look() }
        await engine.lookAtWorkouts(look)
    }

    /// Reads the latest again; returns whether there are older ones to read.
    func refreshWorkouts() async throws -> Bool {
        try await engine?.refreshWorkouts() ?? false
    }

    func loadOlderWorkouts() async throws -> Bool {
        try await engine?.loadOlderWorkouts() ?? false
    }

    /// An activity's, when it may be older than what's been read. Quietly: the page shows what's
    /// cached when it can't be.
    func loadWorkout(ofActivity id: UUID) async {
        guard phase == .loggedIn, !isOffline else { return }
        try? await engine?.readWorkoutIfMissing(ofActivity: id)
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
