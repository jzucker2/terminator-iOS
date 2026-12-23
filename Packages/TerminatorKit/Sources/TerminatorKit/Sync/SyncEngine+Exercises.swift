import Foundation

// Exercises and yoga poses: the library (about 860 KB) is read the first time it's needed, and
// each sync then keeps it up to date (`/changes`). They're changed through the outbox.
extension SyncEngine {
    @discardableResult
    public func addExercise(kind: String, _ fields: ExerciseFields, localID: UUID = UUID()) async throws -> UUID {
        let id = try await store.addExercise(kind: kind, fields, localID: localID)
        kick()
        return id
    }

    /// `old`: what the form opened with, so only what was edited in it changes.
    public func updateExercise(_ localID: UUID, from old: ExerciseFields, to new: ExerciseFields) async throws {
        try await store.updateExercise(localID, from: old, to: new)
        kick()
    }

    public func deleteExercise(_ localID: UUID) async throws {
        try await store.deleteExercise(localID)
        kick()
    }

    /// Brings the cached exercises up to date: the whole library the first time and once the
    /// server's version has changed, else only what the user added or changed.
    public func refreshExercises() async throws {
        try await startRead(.exercises).value
    }

    /// Reads the library if it never has been: exercises added here don't mean that it has.
    public func readExerciseLibraryIfMissing() async throws {
        if try await store.exerciseLibraryVersion() == nil { try await refreshExercises() }
    }

    func pullExercises() async throws {
        let version = try await api.send(API.serverVersion()).version
        guard try await store.exerciseLibraryVersion() == version else { return try await pullExerciseLibrary(version: version) }
        let own = try await allExercises(source: ExerciseWords.own)
        let changed = try await allExercises(source: ExerciseWords.customized)
        try Task.checkCancellation()
        for id in try await store.applyOwnExercises((own + changed).keepingLast()) {
            try Task.checkCancellation()
            var item: ExerciseDTO?
            do { item = try await api.send(API.exercise(id)) } catch APIError.http(status: 404, _) {}
            try Task.checkCancellation()
            try await store.applyExercise(id, item)
        }
    }

    /// `/changes` says the library is another: read again, if it's been read at all.
    func pullChangedExerciseLibrary() async throws {
        guard try await store.exerciseLibraryVersion() != nil else { return }
        try await pullExerciseLibrary(version: try await api.send(API.serverVersion()).version)
    }

    private func pullExerciseLibrary(version: String) async throws {
        let everything = try await allExercises(source: nil)
        try Task.checkCancellation()
        try await store.applyExerciseLibrary(everything, version: version)
    }

    /// Every page. One renamed meanwhile may come twice, or not at all: the next `/changes` has
    /// it, as its cursor is from before this.
    private func allExercises(source: String?) async throws -> [ExerciseDTO] {
        var items: [ExerciseDTO] = []
        var cursor: String?
        repeat {
            try Task.checkCancellation()
            let page = try await api.send(API.exercises(source: source, limit: limits.exercisePageSize, cursor: cursor))
            items += page.items
            cursor = page.nextCursor
        } while cursor != nil
        return items.keepingLast()
    }

    func sendExercise(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addExercise(localID, kind, fields):
            return .exerciseSaved(localID: localID, try await api.send(API.addExercise(kind: kind, fields, clientID: localID)))
        case let .updateExercise(localID, change):
            guard let remote = try await store.exerciseRemoteID(localID) else { return .skipped }
            return .exerciseSaved(localID: localID, try await api.send(API.updateExercise(remote, change)))
        case let .deleteExercise(localID, undoes):
            guard let remote = try await store.exerciseRemoteID(localID) else { return .exerciseDeleted(localID: localID) }
            do {
                _ = try await api.send(API.deleteExercise(remote))
                // The library's as it came: sent again whole if this answer is lost, which is safe.
                if undoes { return .exerciseSaved(localID: localID, try await api.send(API.exercise(remote))) }
            } catch APIError.http(status: 404, _) {}
            return .exerciseDeleted(localID: localID)
        default:
            return .skipped  // not an exercise: `send` passes only these here
        }
    }
}
