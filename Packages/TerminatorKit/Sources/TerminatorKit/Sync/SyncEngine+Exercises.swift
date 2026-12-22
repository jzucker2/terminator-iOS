import Foundation

// Exercises and yoga poses: read as their screen opens rather than with every sync (the library
// is about 860 KB, and `/changes` doesn't list them), and changed through the outbox.
extension SyncEngine {
    @discardableResult
    public func addExercise(kind: String, _ fields: ExerciseFields) async throws -> UUID {
        let id = try await store.addExercise(kind: kind, fields)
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
    /// server's version has changed, else only what the user added or changed. It's done within a
    /// sync, after what's queued is sent, so an answer read before a change was sent can't undo it.
    /// Asked for again while it's under way (the screen opening, and a pull), both get its answer.
    public func refreshExercises() async throws {
        try await startExercisesRefresh().value
    }

    func startExercisesRefresh() throws -> Task<Void, any Error> {
        guard stoppingSyncs == 0 else { throw CancellationError() }
        if let exercisesRefresh { return exercisesRefresh }
        let task = Task {
            defer { exercisesRefresh = nil }
            try await readExercisesInASync()
        }
        exercisesRefresh = task
        return task
    }

    /// Only one at a time (``refreshExercises()``), so how it went is this one's.
    private func readExercisesInASync() async throws {
        try Task.checkCancellation()  // stopped before it began (``cancelSyncs()``)
        exercisesWanted = true
        exercisesError = nil
        let report = await sync(pull: false)
        if exercisesWanted {  // the sync ended before it got to them
            exercisesWanted = false
            switch report.outcome {
            case .offline: throw APIError.offline("You're offline.")
            case .unauthorized: throw APIError.unauthorized
            case let .failed(message): throw APIError.transport(message)
            case .cancelled, .succeeded: throw CancellationError()
            }
        }
        if let exercisesError { throw exercisesError }
    }

    /// Run by a sync, when they've been asked for. An error is their screen's to show: it doesn't
    /// stop the sync from pulling the rest.
    func pullExercisesIfWanted() async throws {
        guard exercisesWanted else { return }
        exercisesWanted = false
        do {
            try await pullExercises()
        } catch {
            exercisesError = error
            if error is CancellationError { throw error }
        }
    }

    private func pullExercises() async throws {
        let version = try await api.send(API.serverVersion()).version
        if try await store.exerciseLibraryVersion() == version {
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
        } else {
            let everything = try await allExercises(source: nil)
            try Task.checkCancellation()
            try await store.applyExerciseLibrary(everything, version: version)
        }
    }

    /// Every page. They go by number, so one added or deleted on the web meanwhile can make one
    /// come twice or not at all, which would then be deleted here: it starts again, a few times.
    private func allExercises(source: String?) async throws -> [ExerciseDTO] {
        for _ in 0..<3 {
            var items: [ExerciseDTO] = []
            var total = 0
            var isSteady = true
            repeat {
                let page = try await api.send(API.exercises(source: source, limit: limits.exercisePageSize, offset: items.count))
                try Task.checkCancellation()
                if !items.isEmpty, page.total != total { isSteady = false }
                total = page.total
                items += page.items
                if page.items.isEmpty { break }
            } while isSteady && items.count < total
            if isSteady, items.count == total, Set(items.map(\.id)).count == total { return items }
        }
        throw APIError.transport("The exercises changed while they were being read. Try again.")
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
