import Foundation
import SwiftData

// Routines, as workouts are kept: what a row shows is the server's, then what's queued for it.
extension SyncStore {
    public func hasRoutines() throws -> Bool { try modelContext.fetchCount(FetchDescriptor<CachedRoutine>()) > 0 }

    /// Stores the whole list. Synced ones that aren't in it were deleted elsewhere.
    public func applyRoutines(_ dtos: [RoutineDTO]) throws {
        let rows = try modelContext.fetch(FetchDescriptor<CachedRoutine>())
        var byRemoteID: [UUID: CachedRoutine] = [:]
        for row in rows {
            if let id = row.remoteID { byRemoteID[id] = row }
        }
        try dropStoredAdds(dtos.map(\.clientID), key: OutboxOperation.routineKey)
        let unsent = Self.byClientID(rows.filter { $0.remoteID == nil }, \.localID)
        try learnDeleted(from: dtos.flatMap(\.fields.entries))
        for (position, dto) in dtos.enumerated() {
            // Added here, stored, and its answer lost: it's this one.
            let made = dto.clientID.flatMap { unsent[$0] }
            let row: CachedRoutine
            if let cached = byRemoteID.removeValue(forKey: dto.id) ?? made {
                row = cached
            } else {
                row = try CachedRoutine(localID: dto.id, fields: dto.fields)
                modelContext.insert(row)
            }
            row.position = position
            try row.setServer(dto)
            try showQueued(on: row)
        }
        for row in byRemoteID.values where row.syncState == .synced { modelContext.delete(row) }
        try modelContext.save()
    }

    private func showQueued(on row: CachedRoutine) throws {
        if let server = row.server { try row.show(server.fields) }
        var state = SyncState.synced
        for queued in try operations(withPrefix: OutboxOperation.routineKey(row.localID)).compactMap(\.operation) {
            switch queued {
            case let .addRoutine(_, fields, _):
                if row.server == nil { try row.show(fields) }
                state = .pendingCreate
            case let .updateRoutine(_, change):
                try row.show(change.applied(to: row.fields))
                if state == .synced { state = .pendingUpdate }
            case .deleteRoutine:
                state = .pendingDelete
            default:
                break
            }
        }
        row.syncState = state
    }

    // MARK: Changed here

    /// Adds one here at once and queues it. Asked again with the same id (Save tapped twice), it's
    /// already here: nothing more is added. `workoutID`: the local id of the workout it's saved from.
    @discardableResult
    public func addRoutine(_ fields: RoutineFields, localID: UUID = UUID(), fromWorkout workoutID: UUID? = nil) throws -> UUID {
        if try isStored(#Predicate<CachedRoutine> { $0.localID == localID }) { return localID }
        var tidy = try RoutineRules.validated(fields)
        let done = try workoutID.flatMap { try workout($0)?.fields.entries } ?? []
        tidy.entries = try markingDeleted(tidy.entries, asIn: done)
        try checkNoneDeleted(tidy.entries, but: done)
        let library = RoutineDTO.library, deleted = SyncState.pendingDelete.rawValue
        let theirs = try modelContext.fetchCount(FetchDescriptor<CachedRoutine>(
            predicate: #Predicate { $0.source != library && $0.syncStateRaw != deleted }
        ))
        if theirs >= RoutineRules.maxPerUser { throw RoutineRules.tooMany }
        let copied = try hasDeletedExercise(tidy.entries) ? workoutID : nil
        // The server checks the whole workout as it copies it, before it's made what was saved here.
        if let copied, let workout = try modelContext.fetch(
            FetchDescriptor<CachedWorkout>(predicate: #Predicate { $0.localID == copied })
        ).first {
            try RoutineRules.checkCanCopy(workout.fields.entries)
        }
        try saveAdd {
            modelContext.insert(try CachedRoutine(localID: localID, fields: tidy))
            let sent = try routineToSend(tidy)  // by the server's ids while they're known, as for an edit
            try enqueue(.addRoutine(localID: localID, fields: sent, workoutID: copied))
            // Copied as the server has the workout, then made what was saved here.
            if copied != nil { try enqueue(.updateRoutine(localID: localID, change: RoutineChange(sent, changed: [.entries]))) }
        }
        return localID
    }

    /// Changes one here at once, and queues what was edited, with any change still queued as one.
    public func updateRoutine(_ localID: UUID, from old: RoutineFields, to new: RoutineFields) throws {
        guard let row = try routine(localID), row.syncState != .pendingDelete else { throw RoutineRules.gone }
        if row.isBuiltIn { throw RoutineRules.builtIn }
        let edit = RoutineChange(from: old, to: new)
        let shown = row.fields
        var tidy = try RoutineRules.validated(edit.applied(to: shown), changed: edit.changed)
        tidy.entries = try markingDeleted(tidy.entries, asIn: shown.entries)
        if edit.changed.contains(.entries) { try checkNoneDeleted(tidy.entries, but: shown.entries) }
        let change = RoutineChange(from: shown, to: tidy)
        guard !change.changed.isEmpty else { return }
        var whole = change
        if let last = try newestOperation(withPrefix: OutboxOperation.routineKey(localID)),
           case let .updateRoutine(_, earlier) = last.operation {
            whole = earlier.merged(with: change)
            modelContext.delete(last)
        }
        // By the server's ids where they're known: once one is deleted, nothing here has it.
        whole.fields.entries = try entriesToSend(whole.fields.entries)
        modelContext.insert(try PendingOperation(operation: .updateRoutine(localID: localID, change: whole)))
        try showQueued(on: row)
        try modelContext.save()
    }

    /// Hides it at once and queues the delete. One never sent just goes. The workouts logged from
    /// it stay.
    public func deleteRoutine(_ localID: UUID) throws {
        guard let row = try routine(localID) else { return }
        if row.isBuiltIn { throw RoutineRules.builtIn }
        let queued = try operations(withPrefix: OutboxOperation.routineKey(localID))
        let addKey = OutboxOperation.routineKey(localID) + "add"
        let kept = try keepNeeded(of: localID, in: queued)
        let dropped = queued.filter { !kept.contains($0.id) }
        let addStays = dropQueued(dropped, butAdd: addKey) || queued.contains { kept.contains($0.id) && $0.entityKey == addKey }
        if row.remoteID == nil, !addStays {
            modelContext.delete(row)
        } else {
            try enqueue(.deleteRoutine(localID: localID))
            try showQueued(on: row)
        }
        try modelContext.save()
    }

    /// Of a routine being deleted, its add and the changes of its exercises, when a workout copied from
    /// it is still to be sent: their ids. As for a workout's.
    private func keepNeeded(of localID: UUID, in queued: [PendingOperation]) throws -> Set<UUID> {
        guard let lastCopy = try lastCopy(of: localID) else { return [] }
        var needed: Set<UUID> = []
        for row in queued where row.id != sending && row.createdAt <= lastCopy {
            switch row.operation {
            case .addRoutine:
                break
            case .updateRoutine(_, var change) where change.changed.contains(.entries):
                change.changed = [.entries]
                try row.rewrite(.updateRoutine(localID: localID, change: change))
            default:
                continue
            }
            needed.insert(row.id)
        }
        return needed
    }

    /// Whether any is an exercise the user has deleted, as far as is known here: the server takes
    /// those only as part of the routine or the workout they're already in.
    func hasDeletedExercise(_ entries: [WorkoutEntry]) throws -> Bool {
        if try !deleted(entries).isEmpty { return true }
        guard try exerciseLibraryVersion() != nil else { return false }
        let used = Set(entries.map(\.exerciseID))
        let deleted = SyncState.pendingDelete.rawValue
        let there = try modelContext.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.syncStateRaw != deleted }))
        return !used.subtracting(there.flatMap { [$0.localID, $0.remoteID].compactMap(\.self) }).isEmpty
    }

    // MARK: Sending

    /// A refused change to an exercise, a workout or a routine: undone, saying what it was.
    func failTraining(_ operation: OutboxOperation, message: String, gone: Bool, notStored: Bool) throws -> String {
        if operation.isWorkout { return try failWorkout(operation, message: message, gone: gone, notStored: notStored) }
        return try operation.isRoutine ? failRoutine(operation, gone: gone) : failExercise(operation, gone: gone)
    }

    /// The server's id for one, known once its add has been sent.
    public func routineRemoteID(_ localID: UUID) throws -> UUID? { try routine(localID)?.remoteID }

    func routineToSend(_ fields: RoutineFields) throws -> RoutineFields {
        var sent = fields
        sent.entries = try entriesToSend(fields.entries)
        return sent
    }

    func completeRoutine(_ outcome: OperationOutcome) throws {
        switch outcome {
        case let .routineSaved(localID, dto):
            try learnDeleted(from: dto.fields.entries)
            guard let row = try routine(localID) else { return }
            try row.setServer(dto)
            try showQueued(on: row)
        case let .routineDeleted(localID):
            if let row = try routine(localID) { modelContext.delete(row) }
        default:
            break
        }
    }

    /// Undoes a refused change, and says what it was. `gone`: the server has no such one.
    func failRoutine(_ operation: OutboxOperation, gone: Bool) throws -> String {
        switch operation {
        case let .addRoutine(localID, _, _):
            try removeRoutine(localID)
            return "Couldn't add a routine"
        case let .updateRoutine(localID, _):
            if gone {
                try removeRoutine(localID)
            } else if let row = try routine(localID) {
                try showQueued(on: row)
            }
            return "Couldn't change a routine"
        case let .deleteRoutine(localID):
            if let row = try routine(localID) { try showQueued(on: row) }
            return "Couldn't delete a routine"
        default:
            return "Couldn't send a change"
        }
    }

    /// The row, with everything queued for it.
    private func removeRoutine(_ localID: UUID) throws {
        for queued in try operations(withPrefix: OutboxOperation.routineKey(localID)) { modelContext.delete(queued) }
        if let row = try routine(localID) { modelContext.delete(row) }
    }

    func routine(_ localID: UUID) throws -> CachedRoutine? {
        let target = localID
        return try modelContext.fetch(FetchDescriptor<CachedRoutine>(predicate: #Predicate { $0.localID == target })).first
    }
}
