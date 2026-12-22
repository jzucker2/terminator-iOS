import Foundation
import SwiftData

// Exercises and yoga poses. What a row shows is always worked out afresh: the server's, then
// what's queued for it in order (``showQueued(on:)``). So a change shows at once, a refused one
// leaves nothing behind, and a pull never loses one still waiting.
extension SyncStore {
    // MARK: Pulled

    /// The server version whose library is cached; nil before it's first read.
    public func exerciseLibraryVersion() throws -> String? {
        try modelContext.fetch(FetchDescriptor<CachedExerciseLibrary>()).first?.version
    }

    /// How many of the library's are cached, those the user changed included.
    public func builtInExerciseCount() throws -> Int {
        let own = ExerciseWords.own
        return try modelContext.fetchCount(FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.source != own }))
    }

    /// Stores the whole library with the user's own in it: anything else synced goes.
    public func applyExerciseLibrary(_ dtos: [ExerciseDTO], version: String) throws {
        let missing = try store(dtos, isNewLibrary: true)
        for row in missing { modelContext.delete(row) }
        try modelContext.delete(model: CachedExerciseLibrary.self)
        modelContext.insert(CachedExerciseLibrary(version: version))
        try modelContext.save()
    }

    /// Stores all the user added or changed. One of their own not there is deleted; a changed one
    /// not there was undone elsewhere, and its id is returned, for the library's to be read.
    public func applyOwnExercises(_ dtos: [ExerciseDTO]) throws -> [UUID] {
        var undone: [UUID] = []
        for row in try store(dtos) {
            if row.source == ExerciseWords.own {
                modelContext.delete(row)
            } else if row.source == ExerciseWords.customized, let id = row.remoteID {
                undone.append(id)
            }
        }
        try modelContext.save()
        return undone
    }

    /// One read by its id; nil: the server has none.
    public func applyExercise(_ id: UUID, _ dto: ExerciseDTO?) throws {
        let target: UUID? = id
        guard let row = try modelContext.fetch(
            FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.remoteID == target })
        ).first else { return }
        if let dto {
            try row.setServer(dto)
            try showQueued(on: row)
        } else if row.syncState == .synced {
            modelContext.delete(row)
        }
        try modelContext.save()
    }

    /// Updates or adds each, and returns the synced rows that weren't there. A new library may
    /// have changed what the user's versions were made from, which it doesn't send.
    private func store(_ dtos: [ExerciseDTO], isNewLibrary: Bool = false) throws -> [CachedExercise] {
        let rows = try modelContext.fetch(FetchDescriptor<CachedExercise>())
        var byRemoteID: [UUID: CachedExercise] = [:]
        for row in rows {
            if let id = row.remoteID { byRemoteID[id] = row }
        }
        let unsent = Self.byClientID(rows.filter { $0.remoteID == nil }, \.localID)
        for dto in dtos {
            // Added here, stored, and its answer lost: it's this one, its add still queued.
            let made = dto.clientID.flatMap { unsent[$0] }
            if let row = byRemoteID.removeValue(forKey: dto.id) ?? made {
                try row.setServer(dto, keepingOriginal: !isNewLibrary)
                try showQueued(on: row)
            } else {
                let row = try CachedExercise(dto: dto)
                row.serverData = nil
                modelContext.insert(row)
            }
        }
        return byRemoteID.values.filter { $0.syncState == .synced }
    }

    /// Shows the server's with what's queued on top, and marks what's waiting.
    private func showQueued(on row: CachedExercise) throws {
        if let server = row.server { try row.show(server) }
        var state = SyncState.synced
        for queued in try operations(withPrefix: OutboxOperation.exerciseKey(row.localID)).compactMap(\.operation) {
            switch queued {
            case let .addExercise(_, _, fields):
                if row.server == nil { try row.show(fields) }
                state = .pendingCreate
            case let .updateExercise(_, change):
                try row.show(change)
                if state == .synced { state = .pendingUpdate }
            case let .deleteExercise(_, undoes):
                if undoes, let original = row.original { try row.show(original) }
                state = undoes ? .pendingUpdate : .pendingDelete
            default:
                break
            }
        }
        row.syncState = state
        if state == .synced { row.serverData = nil }
    }

    // MARK: Changed here

    /// Adds one of the user's own here at once and queues it; returns its local id. Asked again
    /// with the same id (Save tapped twice), it's already here: nothing more is added.
    @discardableResult
    public func addExercise(kind: String, _ fields: ExerciseFields, localID: UUID = UUID()) throws -> UUID {
        if try exercise(localID) != nil { return localID }
        let tidy = try ExerciseRules.validated(fields, kind: kind)
        try checkRoomForExercise()
        modelContext.insert(try CachedExercise(localID: localID, kind: kind, fields: tidy))
        try enqueue(.addExercise(localID: localID, kind: kind, fields: tidy))
        try modelContext.save()
        return localID
    }

    /// Changes one here at once, and queues what changed, as one change with any still queued. One
    /// whose add isn't sent keeps that as it is, the change sent after it.
    public func updateExercise(_ localID: UUID, from old: ExerciseFields, to new: ExerciseFields) throws {
        guard let row = try exercise(localID), row.syncState != .pendingDelete else { throw ExerciseRules.Problem.gone }
        if row.syncState == .pendingUpdate, row.original == nil, try isBeingUndone(localID) {
            throw ExerciseRules.Problem.beingUndone  // what it goes back to isn't known yet
        }
        // Only what was edited in the form: the row may have changed under it.
        let edit = ExerciseChange(from: old, to: new)
        let tidy = try ExerciseRules.validated(edit, on: row.fields, kind: row.kind)
        let change = ExerciseChange(from: row.fields, to: tidy)
        guard !change.changed.isEmpty else { return }
        if row.source == ExerciseWords.library { try checkRoomForExercise() }
        try keepServer(of: row)
        let waiting = try waitingChange(to: localID)
        try enqueue(.updateExercise(localID: localID, change: waiting?.merged(with: change) ?? change))
        try showQueued(on: row)
        try modelContext.save()
    }

    /// Deletes one of the user's own (hidden at once), or undoes their changes to the library's.
    /// One never sent just goes. One of the library's as it came stays.
    public func deleteExercise(_ localID: UUID) throws {
        guard let row = try exercise(localID), row.source != ExerciseWords.library else { return }
        let queued = try operations(withPrefix: OutboxOperation.exerciseKey(localID))
        let isBeingAdded = queued.contains { $0.id == sending }
        try keepServer(of: row)
        for operation in queued where operation.id != sending { modelContext.delete(operation) }
        if row.remoteID == nil, !isBeingAdded {
            modelContext.delete(row)
        } else {
            try enqueue(.deleteExercise(localID: localID, undoes: row.source == ExerciseWords.customized))
            try showQueued(on: row)
        }
        try modelContext.save()
    }

    /// The server's id for one, known once its add has been sent.
    public func exerciseRemoteID(_ localID: UUID) throws -> UUID? { try exercise(localID)?.remoteID }

    // MARK: Answers and refusals

    func completeExercise(_ outcome: OperationOutcome) throws {
        switch outcome {
        case let .exerciseSaved(localID, dto):
            guard let row = try exercise(localID) else { return }
            try row.setServer(dto)
            try showQueued(on: row)
        case let .exerciseDeleted(localID):
            if let row = try exercise(localID) { modelContext.delete(row) }
        default:
            break
        }
    }

    /// Undoes a refused change, and says what it was. `gone`: the server has no such one.
    func failExercise(_ operation: OutboxOperation, gone: Bool) throws -> String {
        switch operation {
        case let .addExercise(localID, _, _):
            try removeExercise(localID)
            return "Couldn't add an exercise"
        case let .updateExercise(localID, _):
            if gone {
                try removeExercise(localID)
            } else if let row = try exercise(localID) {
                try showQueued(on: row)
            }
            return "Couldn't change an exercise"
        case let .deleteExercise(localID, undoes):
            if let row = try exercise(localID) { try showQueued(on: row) }
            return undoes ? "Couldn't undo your changes to an exercise" : "Couldn't delete an exercise"
        default:
            return "Couldn't send a change"
        }
    }

    // MARK: Helpers

    private func exercise(_ localID: UUID) throws -> CachedExercise? {
        let target = localID
        return try modelContext.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.localID == target })).first
    }

    /// The row, with everything queued for it.
    private func removeExercise(_ localID: UUID) throws {
        for queued in try operations(withPrefix: OutboxOperation.exerciseKey(localID)) { modelContext.delete(queued) }
        if let row = try exercise(localID) { modelContext.delete(row) }
    }

    /// The changes queued for it as one, the newest winning: there can be more than one when a
    /// send failed after another was made. What was changed before an undo stays undone.
    private func waitingChange(to localID: UUID) throws -> ExerciseChange? {
        var waiting: ExerciseChange?
        for queued in try operations(withPrefix: OutboxOperation.exerciseKey(localID)) {
            switch queued.operation {
            case let .updateExercise(_, change) where queued.id != sending:
                waiting = waiting?.merged(with: change) ?? change
            case .deleteExercise:
                waiting = nil
            default:
                break
            }
        }
        return waiting
    }

    /// Before the first change is shown on it.
    private func keepServer(of row: CachedExercise) throws {
        guard row.serverData == nil, let server = row.server else { return }
        row.serverData = try JSONCoding.makeEncoder().encode(server)
    }

    private func isBeingUndone(_ localID: UUID) throws -> Bool {
        try operations(withPrefix: OutboxOperation.exerciseKey(localID)).contains {
            if case .deleteExercise = $0.operation { true } else { false }
        }
    }

    private func checkRoomForExercise() throws {
        let library = ExerciseWords.library
        let deleted = SyncState.pendingDelete.rawValue
        let theirs = try modelContext.fetchCount(FetchDescriptor<CachedExercise>(
            predicate: #Predicate { $0.source != library && $0.syncStateRaw != deleted }
        ))
        if theirs >= ExerciseRules.maxPerUser { throw ExerciseRules.Problem.tooMany }
    }
}
