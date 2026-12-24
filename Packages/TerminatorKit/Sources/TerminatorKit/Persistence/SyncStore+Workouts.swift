import Foundation
import SwiftData

// Workouts, as exercises are kept: what a row shows is the server's, then what's queued for it.
extension SyncStore {
    // MARK: Pulled

    /// Stores a page read latest first. `upTo`: the day it was asked for back from (nil: today).
    /// `isLast`: there's nothing older. Synced ones of the days it covers that aren't in it were
    /// deleted elsewhere (its last day may go on in the next page, so that one waits), unless
    /// `keepsMissing`: the reader finds out what became of each.
    public func applyWorkouts(_ dtos: [WorkoutDTO], upTo: DayKey?, isLast: Bool, keepsMissing: Bool = false) throws {
        let missing = try storeWorkouts(dtos)
        if keepsMissing { return try modelContext.save() }
        let oldest = dtos.last?.fields.doneOn.rawValue
        for row in missing where upTo.map({ row.dayKey <= $0.rawValue }) ?? true {
            if isLast || oldest.map({ row.dayKey > $0 }) ?? false { modelContext.delete(row) }
        }
        try modelContext.save()
    }

    /// The server's ids of those kept as it has them, nothing queued.
    /// `upTo`: only of that day and before.
    func syncedWorkoutIDs(upTo day: DayKey? = nil) throws -> Set<UUID> {
        let synced = SyncState.synced.rawValue
        let rows = try modelContext.fetch(FetchDescriptor<CachedWorkout>(predicate: #Predicate { $0.syncStateRaw == synced }))
            .filter { row in day.map { row.dayKey <= $0.rawValue } ?? true }
        return Set(rows.compactMap(\.remoteID))
    }

    /// Stores an activity's; returns the ids of those shown for it that aren't its any more.
    public func applyWorkouts(_ dtos: [WorkoutDTO], ofActivity activityID: UUID) throws -> [UUID] {
        let missing = try storeWorkouts(dtos).filter { $0.activityID == activityID }.compactMap(\.remoteID)
        try modelContext.save()
        return missing
    }

    /// One read by its id; nil: the server has none.
    public func applyWorkout(_ id: UUID, _ dto: WorkoutDTO?) throws {
        let target: UUID? = id
        guard let row = try modelContext.fetch(
            FetchDescriptor<CachedWorkout>(predicate: #Predicate { $0.remoteID == target })
        ).first else { return }
        if let dto {
            try learnDeleted(from: dto.fields.entries)
            try row.takeServer(dto)
            try showQueued(on: row)
        } else if row.syncState == .synced {
            modelContext.delete(row)
        }
        try modelContext.save()
    }

    /// Updates or adds each, and returns the synced rows that weren't there.
    func storeWorkouts(_ dtos: [WorkoutDTO]) throws -> [CachedWorkout] {
        let rows = try modelContext.fetch(FetchDescriptor<CachedWorkout>())
        var byRemoteID: [UUID: CachedWorkout] = [:]
        for row in rows {
            if let id = row.remoteID { byRemoteID[id] = row }
        }
        // One added again after its copy on the server was deleted still has that one's id.
        // (Before its add is dropped, which may be all that says so.)
        let unsent = Self.byClientID(
            rows.filter { $0.remoteID == nil || [.pendingCreate, .pendingDelete].contains($0.syncState) }, \.localID
        )
        try dropStoredAdds(dtos.map(\.clientID), key: OutboxOperation.workoutKey)
        try learnDeleted(from: dtos.flatMap(\.fields.entries))
        for dto in dtos {
            // Added here, stored, and its answer lost: it's this one.
            let made = dto.clientID.flatMap { unsent[$0] }
            if let row = byRemoteID.removeValue(forKey: dto.id) ?? made {
                if let before = row.remoteID { byRemoteID[before] = nil }
                // One given up on that was stored after all: what's been changed here since is
                // sent, rather than undone by what the server has.
                let edit = row.refusal == nil || row.remoteID != nil ? nil : row.editSinceStored
                try row.takeServer(dto)
                if let edit, !edit.changed.isEmpty { try enqueue(.updateWorkout(localID: row.localID, change: edit)) }
                try showQueued(on: row)
            } else {
                let row = try CachedWorkout(localID: dto.id, fields: dto.fields, createdAt: dto.createdAt)
                try row.setServer(dto)
                row.syncState = .synced
                modelContext.insert(row)
            }
        }
        return byRemoteID.values.filter { $0.syncState == .synced }
    }

    private func showQueued(on row: CachedWorkout) throws {
        let operations = try operations(withPrefix: OutboxOperation.workoutKey(row.localID))
        if row.refusal != nil, operations.isEmpty { return }  // as it was logged, till it's put right
        if let server = row.server { try row.show(server.fields) }
        var state = SyncState.synced
        for queued in operations.compactMap(\.operation) {
            switch queued {
            case let .addWorkout(_, fields, _):
                if row.server == nil { try row.show(fields) }
                state = .pendingCreate
            case let .updateWorkout(_, change):
                try row.show(change.applied(to: row.fields))
                if state == .synced { state = .pendingUpdate }
            case .deleteWorkout:
                state = .pendingDelete
            default:
                break
            }
        }
        row.syncState = state
    }

    // MARK: Changed here

    /// Logs one here at once and queues it. Asked again with the same id (Save tapped twice), it's
    /// already here: nothing more is added. `routineID`: the local id of the routine it's logged from.
    @discardableResult
    public func addWorkout(
        _ fields: WorkoutFields, localID: UUID = UUID(), fromRoutine routineID: UUID? = nil,
        serverTimeZone: String? = nil, now: Date = .now
    ) throws -> UUID {
        if try isStored(#Predicate<CachedWorkout> { $0.localID == localID }) { return localID }
        var tidy = try WorkoutRules.validated(fields, today: try accountDay(now, serverTimeZone))
        tidy.startedFrom = routineID
        let planned = try routineID.flatMap { try routine($0)?.fields.entries } ?? []
        tidy.entries = try markingDeleted(tidy.entries, asIn: planned)
        try checkNoneDeleted(tidy.entries, but: planned)
        try checkIsFree(tidy.activityID, for: localID)
        try saveAdd {
            modelContext.insert(try CachedWorkout(localID: localID, fields: tidy, createdAt: now))
            // Sent as it is here, rather than as the server has the routine, which may have changed.
            // Only the routine can bring in an exercise that's been deleted: then it's logged from that,
            // and made what was saved here.
            let copied = try hasDeletedExercise(tidy.entries) ? routineID : nil
            let sent = try workoutToSend(tidy)  // by the server's ids while they're known, as for an edit
            try enqueue(.addWorkout(localID: localID, fields: sent, routineID: copied))
            if copied != nil { try enqueue(.updateWorkout(localID: localID, change: WorkoutChange(sent, changed: [.name, .entries]))) }
        }
        return localID
    }

    /// Changes one here at once, and queues what was edited, with any change still queued as one.
    /// One the server refused to add is added again as it is now.
    public func updateWorkout(
        _ localID: UUID, from old: WorkoutFields, to new: WorkoutFields, serverTimeZone: String? = nil, now: Date = .now
    ) throws {
        guard let row = try workout(localID), row.syncState != .pendingDelete else { throw WorkoutRules.Problem.gone }
        let edit = WorkoutChange(from: old, to: new)
        let shown = row.fields
        if edit.changed.contains(.activityID) { try checkIsFree(new.activityID, for: localID) }
        if row.refusal != nil {
            var tidy = try WorkoutRules.validated(edit.applied(to: shown), today: try accountDay(now, serverTimeZone))
            tidy.entries = try markingDeleted(tidy.entries, asIn: shown.entries)
            // The server may have it already, with all it's shown with.
            let isStored = row.remoteID != nil || row.mayBeStored
            let planned = try tidy.startedFrom.flatMap { try routine($0)?.fields.entries } ?? []
            try checkNoneDeleted(tidy.entries, but: isStored ? shown.entries + planned : planned)
            try row.show(tidy)
            row.refusal = nil
            let copied = try hasDeletedExercise(tidy.entries) ? tidy.startedFrom : nil
            let sent = try workoutToSend(tidy)
            try enqueue(.addWorkout(localID: localID, fields: sent, routineID: copied))
            // One given up on after errors may be stored all the same, and the server would answer
            // with that one: the change makes it as it is now.
            try enqueue(.updateWorkout(localID: localID, change: .everything(of: sent)))
            try showQueued(on: row)
            try modelContext.save()
            return
        }
        let today = try accountDay(now, serverTimeZone)
        var tidy = try WorkoutRules.validated(edit.applied(to: shown), changed: edit.changed, today: today)
        tidy.entries = try markingDeleted(tidy.entries, asIn: shown.entries)
        if edit.changed.contains(.entries) { try checkNoneDeleted(tidy.entries, but: shown.entries) }
        let change = WorkoutChange(from: shown, to: tidy)
        guard !change.changed.isEmpty else { return }
        // Attaching or detaching it goes on its own, so a refusal undoes nothing else.
        var whole = change
        whole.fields.startedFrom = nil  // only the rest of its add has it, and keeps it when merged with this
        if !change.changed.contains(.activityID), let last = try newestOperation(withPrefix: OutboxOperation.workoutKey(localID)),
           case let .updateWorkout(_, earlier) = last.operation, !earlier.changed.contains(.activityID) {
            whole = earlier.merged(with: change)
            modelContext.delete(last)
        }
        // By the server's ids where they're known: once one is deleted, nothing here has it.
        whole.fields.entries = try entriesToSend(whole.fields.entries)
        modelContext.insert(try PendingOperation(operation: .updateWorkout(localID: localID, change: whole)))
        try showQueued(on: row)
        try modelContext.save()
    }

    /// Hides it at once and queues the delete. One never sent just goes.
    public func deleteWorkout(_ localID: UUID) throws {
        guard let row = try workout(localID) else { return }
        let queued = try operations(withPrefix: OutboxOperation.workoutKey(localID))
        let addKey = OutboxOperation.workoutKey(localID) + "add"
        // An add sent again since it was given up on keeps its place too, before what follows it.
        let needed = try keepNeeded(of: localID, in: queued)
        let kept = queued.filter { needed.contains($0.id) || (row.mayBeStored && $0.entityKey == addKey) }
        let dropped = queued.filter { operation in !kept.contains { $0.id == operation.id } }
        var addStays = dropQueued(dropped, butAdd: addKey) || kept.contains { $0.entityKey == addKey }
        // One given up on may be there all the same: only adding it again tells, and gives its id.
        if !addStays, row.mayBeStored {
            let fields = try workoutToSend(row.fields)
            let copied = try hasDeletedExercise(fields.entries) ? fields.startedFrom : nil
            try enqueue(.addWorkout(localID: localID, fields: fields, routineID: copied))
            addStays = true
        }
        if row.remoteID == nil, !addStays {
            for operation in kept { modelContext.delete(operation) }
            modelContext.delete(row)
        } else {
            row.refusal = nil  // so a refused delete shows the server's
            try enqueue(.deleteWorkout(localID: localID))
            try showQueued(on: row)
        }
        try modelContext.save()
    }

    /// Of a workout being deleted, the queued changes others still need, made to do only that; their ids:
    /// the first of its activity, to only take it off, since another may be attached to that one before
    /// the delete is sent; and its add and exercises, when a routine copied from it is still to be sent.
    /// They're the same operations, in their places, so a push under way finds them; the delete goes last.
    private func keepNeeded(of localID: UUID, in queued: [PendingOperation]) throws -> Set<UUID> {
        let lastCopy = try lastCopy(of: localID)
        var needed: Set<UUID> = [], isDetached = false
        for row in queued where row.id != sending {
            let isCopied = lastCopy.map { row.createdAt <= $0 } ?? false
            switch row.operation {
            case .addWorkout(_, var fields, let routine) where isCopied:
                fields.activityID = nil  // nothing needs it there, and it may be taken
                try row.rewrite(.addWorkout(localID: localID, fields: fields, routineID: routine))
            case .updateWorkout(_, var change):
                change.changed.formIntersection(isCopied ? [.entries, .activityID] : [.activityID])
                if isDetached { change.changed.remove(.activityID) }
                if change.changed.isEmpty { continue }
                isDetached = isDetached || change.changed.contains(.activityID)
                change.fields.activityID = nil
                try row.rewrite(.updateWorkout(localID: localID, change: change))
            default:
                continue
            }
            needed.insert(row.id)
        }
        return needed
    }

    /// An activity has one workout at most: throws when another has this one, as far as it's known here.
    private func checkIsFree(_ activityID: UUID?, for localID: UUID) throws {
        guard let activityID else { return }
        if try modelContext.fetch(CachedWorkout.of(activity: activityID)).contains(where: { $0.localID != localID }) {
            throw WorkoutRules.Problem.activityTaken
        }
    }

    /// What clearing this phone would lose: the changes queued, and workouts the server refused.
    public func unsentCount() throws -> Int {
        try pendingCount() + refusedWorkoutCount()
    }

    /// Only on this phone, though nothing's queued for them.
    public func refusedWorkoutCount() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<CachedWorkout>(predicate: #Predicate { $0.refusal != nil }))
    }

    // MARK: Sending

    /// The server's id for one, known once its add has been sent.
    public func workoutRemoteID(_ localID: UUID) throws -> UUID? { try workout(localID)?.remoteID }

    /// Its exercises by the server's ids: one added here had only a local one when it was picked,
    /// and its add was sent before this.
    func workoutToSend(_ fields: WorkoutFields) throws -> WorkoutFields {
        var sent = fields
        sent.entries = try entriesToSend(fields.entries)
        return sent
    }

    func entriesToSend(_ entries: [WorkoutEntry]) throws -> [WorkoutEntry] {
        let used = Set(entries.map(\.exerciseID))
        var remote: [UUID: UUID] = [:]
        for row in try modelContext.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate { used.contains($0.localID) })) {
            remote[row.localID] = row.remoteID
        }
        remote.merge(forgottenExercises) { known, _ in known }
        return entries.map { entry in
            var sent = entry
            sent.exerciseID = remote[entry.exerciseID] ?? entry.exerciseID
            return sent
        }
    }

    func completeWorkout(_ outcome: OperationOutcome) throws {
        switch outcome {
        case let .workoutSaved(localID, dto):
            try learnDeleted(from: dto.fields.entries)
            guard let row = try workout(localID) else { return }
            try row.setServer(dto)
            try showQueued(on: row)
        case let .workoutDeleted(localID):
            if let row = try workout(localID) { modelContext.delete(row) }
        default:
            break
        }
    }

    /// Undoes a refused change, and says what it was. `gone`: the server has no such one. A
    /// refused add isn't undone: it may be all there is of an hour's work, so it stays, with why,
    /// and any changes made to it since, to be put right.
    func failWorkout(_ operation: OutboxOperation, message: String, gone: Bool, notStored: Bool) throws -> String {
        switch operation {
        case let .addWorkout(localID, fields, routineID):
            if let row = try workout(localID) {
                let isDeleted = row.syncState == .pendingDelete
                try dropQueued(for: localID)
                if isDeleted {
                    modelContext.delete(row)
                } else {
                    row.refusal = message
                    if !notStored { try row.keepMaybeStored(routineID == nil ? fields : nil) }
                }
            }
            return "Couldn't save a workout"
        case let .updateWorkout(localID, change):
            // The rest of an add: undone, it would be the routine's sets, not those that were done.
            if let routineID = change.fields.startedFrom, let row = try workout(localID), row.syncState != .pendingDelete {
                var logged = row.fields
                logged.startedFrom = routineID
                try dropQueued(for: localID)
                try row.show(logged)
                row.refusal = message
                row.syncState = .pendingCreate
                return "Couldn't save a workout"
            }
            try undo(localID, gone: gone)
            return "Couldn't change a workout"
        case let .deleteWorkout(localID):
            try undo(localID, gone: false)
            return "Couldn't delete a workout"
        default:
            return "Couldn't send a change"
        }
    }

    private func undo(_ localID: UUID, gone: Bool) throws {
        guard let row = try workout(localID) else { return }
        guard gone else { return try showQueued(on: row) }
        try dropQueued(for: localID)
        modelContext.delete(row)
    }

    private func dropQueued(for localID: UUID) throws {
        for later in try operations(withPrefix: OutboxOperation.workoutKey(localID)) { modelContext.delete(later) }
    }

    func workout(_ localID: UUID) throws -> CachedWorkout? {
        let target = localID
        return try modelContext.fetch(FetchDescriptor<CachedWorkout>(predicate: #Predicate { $0.localID == target })).first
    }

    /// Today where the account is: in the server's time zone when it has none.
    private func accountDay(_ now: Date, _ serverTimeZone: String?) throws -> DayKey {
        WorkoutRules.day(of: now, timeZone: try accountTimeZone() ?? serverTimeZone)
    }

    /// The account's own time zone; nil: it goes by the server's.
    func accountTimeZone() throws -> String? {
        try modelContext.fetch(FetchDescriptor<CachedProfile>()).first?.ownTimeZone
    }
}
