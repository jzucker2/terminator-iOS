import Foundation
import TerminatorKit

// Exercises and yoga poses (the server's 0.91.0): the library is read when first needed, and
// each sync keeps it up to date. Changed offline first.
extension AppModel {
    /// Reads them again (pull to refresh); the first time, that's the whole library.
    func refreshExercises() async throws {
        try await engine?.refreshExercises()
    }

    func readExerciseLibraryIfMissing() async throws {
        try await engine?.readExerciseLibraryIfMissing()
    }

    /// `localID`: the form's, the same each time it saves, so it's added once.
    func addExercise(kind: String, _ fields: ExerciseFields, localID: UUID) async throws {
        try await engine?.addExercise(kind: kind, fields, localID: localID)
    }

    /// `old`: what the form opened with.
    func updateExercise(_ localID: UUID, from old: ExerciseFields, to new: ExerciseFields) async throws {
        try await engine?.updateExercise(localID, from: old, to: new)
    }

    /// Deletes one of the user's own, or undoes their changes to one of the library's.
    func deleteExercise(_ localID: UUID) async throws {
        try await engine?.deleteExercise(localID)
    }
}
