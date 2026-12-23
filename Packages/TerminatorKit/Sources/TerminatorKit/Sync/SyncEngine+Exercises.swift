import Foundation

// Exercises and yoga poses: read as their screen opens rather than with every sync (the library
// is about 860 KB, and `/changes` doesn't list them), and changed through the outbox.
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
        if try await store.exerciseLibraryVersion() == version {
            try await pullOwnExercises()
            // One missing is the library's, so what's just been read wouldn't bring it.
            if try await store.builtInExerciseCount() == builtInExercisesOnServer() { return }
        }
        try await pullExerciseLibrary(version: version)
    }

    private func pullOwnExercises() async throws {
        let own = try await allExercises(source: ExerciseWords.own)
        let changed = try await allExercises(source: ExerciseWords.customized)
        try Task.checkCancellation()
        for id in try await store.applyOwnExercises(own + changed) {
            try Task.checkCancellation()
            var item: ExerciseDTO?
            do { item = try await api.send(API.exercise(id)) } catch APIError.http(status: 404, _) {}
            try Task.checkCancellation()
            try await store.applyExercise(id, item)
        }
    }

    private func pullExerciseLibrary(version: String) async throws {
        for _ in 0..<3 {
            let everything = try await allExercises(source: nil)
            let builtIn = everything.count { $0.source != ExerciseWords.own }
            guard try await builtInExercisesOnServer() == builtIn else { continue }
            try Task.checkCancellation()
            return try await store.applyExerciseLibrary(everything, version: version)
        }
        throw Self.exercisesKeptMoving
    }

    /// How many the library has, those the user changed included: always the same for a server's
    /// version. So having as many is having them all, whatever moved while they were read. (One
    /// changed between these two requests makes it wrong this once; the next refresh counts again.)
    private func builtInExercisesOnServer() async throws -> Int {
        let asItCame = try await api.send(API.exercises(source: ExerciseWords.library, limit: 1, offset: 0)).total
        return try await asItCame + api.send(API.exercises(source: ExerciseWords.customized, limit: 1, offset: 0)).total
    }

    private static let exercisesKeptMoving = APIError.transport("The exercises changed while they were being read. Try again.")

    /// Every page. They go by number, so one added or deleted on the web meanwhile moves the rest,
    /// and one could be missed, which would then be deleted here, or never be read. So each page
    /// begins with the last of the one before: when it doesn't, or the total isn't the same, it
    /// starts again, a few times. It has to be just as it was, not only the same one: they're in
    /// order of name, so one renamed can stay in its place while another goes past it.
    private func allExercises(source: String?) async throws -> [ExerciseDTO] {
        for _ in 0..<3 {
            if let items = try await exercisesReadOnce(source: source) { return items }
        }
        throw Self.exercisesKeptMoving
    }

    /// Nil when they moved while they were read.
    private func exercisesReadOnce(source: String?) async throws -> [ExerciseDTO]? {
        let first = try await api.send(API.exercises(source: source, limit: limits.exercisePageSize, offset: 0))
        var items = first.items
        while items.count < first.total, let last = items.last {
            try Task.checkCancellation()
            let page = try await api.send(
                API.exercises(source: source, limit: limits.exercisePageSize, offset: items.count - 1)
            )
            guard page.total == first.total, page.items.first == last, page.items.count > 1 else { return nil }
            items += page.items.dropFirst()
        }
        try Task.checkCancellation()
        return items.count == first.total && Set(items.map(\.id)).count == items.count ? items : nil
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
