import Foundation
import SwiftData

/// Every write to the cache goes through here, on the actor's own `ModelContext` off the main
/// thread. When it saves, SwiftData merges the changes into the main context, so `@Query` views
/// update without the main thread doing the work.
///
/// Only `Sendable` values (DTOs, ids) cross in and out; model objects never leave the actor.
@ModelActor
public actor SyncStore {
    /// Makes the store on a background executor. (A `ModelActor` made on the main thread can end
    /// up doing its work there.)
    public static func make(container: ModelContainer) async -> SyncStore {
        await Task.detached(priority: .utility) { SyncStore(modelContainer: container) }.value
    }

    private var calendar: Calendar { .current }
    /// The operation ``SyncEngine`` is sending now. A later change never replaces or merges into
    /// it: it's queued beside it, so the answer (or a refusal) still finds the one it's for.
    var sending: UUID?

    // MARK: Pulled from the server

    public func applyProfile(_ dto: UserDTO, syncedAt: Date = .now) throws {
        let profiles = try modelContext.fetch(FetchDescriptor<CachedProfile>())
        let profile = profiles.first { $0.userID == dto.id } ?? {
            let made = CachedProfile(dto: dto)
            modelContext.insert(made)
            return made
        }()
        for other in profiles where other.userID != dto.id {
            modelContext.delete(other)
        }
        profile.update(from: dto)
        profile.lastSyncedAt = syncedAt
        try showQueuedPreferences()
        try modelContext.save()
    }

    /// Stores activities from the server. `complete`: these are all of them, so any other synced
    /// row was deleted there. Otherwise only rows as new as the oldest one sent are checked.
    /// Rows with a change still queued keep it.
    public func applyActivities(_ dtos: [ActivityDTO], complete: Bool) throws {
        let byID = try upsertActivities(dtos)
        let oldest = dtos.compactMap(\.startDate).min()
        for row in byID.values where row.syncState == .synced {
            if complete || Self.isWithinWindow(row.startDate, oldest: oldest) {
                modelContext.delete(row)
            }
        }
        try modelContext.save()
    }

    /// Stores one activity as the server answered it (its full details fetched), with what's
    /// still queued for it shown on top. Unlike a page, it says nothing about the others.
    /// An answer older than what's stored (its `detailsFetchedAt` earlier, which the server only
    /// moves on) is dropped: one that took its time would otherwise put back what a later fetch
    /// or sync replaced, and an incremental sync wouldn't bring that again.
    public func storeActivity(_ dto: ActivityDTO) throws {
        let id = dto.id
        let stored = try modelContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == id })).first
        if let newer = stored?.detailsFetchedAt, dto.detailsFetchedAt.map({ $0 < newer }) ?? true { return }
        _ = try upsertActivities([dto])
        try modelContext.save()
    }

    /// Stores these as the server has them, and returns the cached rows that weren't among them.
    private func upsertActivities(_ dtos: [ActivityDTO]) throws -> [UUID: CachedActivity] {
        let existing = try modelContext.fetch(FetchDescriptor<CachedActivity>())
        var byID = Dictionary(existing.map { ($0.remoteID, $0) }, uniquingKeysWith: { first, _ in first })
        let queued = try queuedActivityChanges()
        for dto in dtos {
            if let row = byID.removeValue(forKey: dto.id) {
                // The server's values, with what's still queued shown on top. So a refused change
                // goes back to the server's at once, while one still waiting stays on show.
                row.update(from: dto)
                Self.show(queued[dto.id] ?? [], on: row)
            } else {
                // Changed (from a notification) before it was ever pulled: show the change.
                let row = CachedActivity(dto: dto)
                Self.show(queued[dto.id] ?? [], on: row)
                modelContext.insert(row)
            }
        }
        return byID
    }

    public func applyMeasurements(_ dtos: [MeasurementDTO], complete: Bool) throws {
        let byRemoteID = try upsertMeasurements(dtos)
        let oldest = dtos.map(\.measuredAt).min()
        for row in byRemoteID.values where row.syncState == .synced {
            if complete || Self.isWithinWindow(row.measuredAt, oldest: oldest) {
                modelContext.delete(row)
            }
        }
        try modelContext.save()
    }

    private func upsertMeasurements(_ dtos: [MeasurementDTO]) throws -> [UUID: CachedMeasurement] {
        let existing = try modelContext.fetch(FetchDescriptor<CachedMeasurement>())
        var byRemoteID: [UUID: CachedMeasurement] = [:]
        for row in existing {
            if let remoteID = row.remoteID { byRemoteID[remoteID] = row }
        }
        for dto in dtos {
            if let row = byRemoteID.removeValue(forKey: dto.id) {
                if row.syncState == .synced {
                    row.update(from: dto)
                }
            } else {
                modelContext.insert(CachedMeasurement(dto: dto))
            }
        }
        return byRemoteID
    }

    public func applyDays(_ dtos: [DayDTO], complete: Bool) throws {
        let byKey = try upsertDays(dtos)
        let oldest = dtos.map(\.day).min()
        for row in byKey.values where row.syncState == .synced {
            if complete || (oldest.map { row.dayKey >= $0.rawValue } ?? false) {
                modelContext.delete(row)
            }
        }
        try modelContext.save()
    }

    private func upsertDays(_ dtos: [DayDTO]) throws -> [String: CachedDay] {
        let existing = try modelContext.fetch(FetchDescriptor<CachedDay>())
        // Every cached day's date again from its day, as an unchanged day isn't sent again: one saved
        // before days were read as Gregorian, or in another time zone, would keep its old date.
        for row in existing {
            if let date = DayKey(rawValue: row.dayKey)?.date(calendar: calendar), row.date != date { row.date = date }
        }
        var byKey = Dictionary(existing.map { ($0.dayKey, $0) }, uniquingKeysWith: { first, _ in first })
        for dto in dtos {
            if let row = byKey.removeValue(forKey: dto.day.rawValue) {
                if row.syncState == .synced {
                    row.update(from: dto)
                }
            } else {
                modelContext.insert(CachedDay(dto: dto, calendar: calendar))
            }
        }
        return byKey
    }

    /// Whether this user's profile is cached: if not, the cache is new (logged in again, or
    /// started over) and a `/changes` cursor kept from before would leave it empty.
    public func hasProfile(_ userID: UUID) throws -> Bool {
        let target = userID
        return try modelContext.fetchCount(FetchDescriptor<CachedProfile>(predicate: #Predicate { $0.userID == target })) > 0
    }

    /// Stores a `/changes` answer's activities, measurements and days, and its deleted check-ins,
    /// in one save: what was
    /// deleted first (a day deleted and sent again since is in both), then what changed. Nothing
    /// else is touched: unlike a full pull, an answer never says what's missing.
    ///
    /// A deleted row with a change still queued keeps it, as in any pull. The change is then
    /// sent and refused as gone (a `404`), and that removes the row (``fail(_:message:activityGone:)``;
    /// a delete of it counts as done), since the deletion isn't listed again.
    public func applyChanges(_ changes: ChangesDTO) throws {
        let activityIDs = Set(changes.deleted.activities)
        for row in try modelContext.fetch(FetchDescriptor<CachedActivity>())
        where row.syncState == .synced && activityIDs.contains(row.remoteID) {
            modelContext.delete(row)
        }
        let measurementIDs = Set(changes.deleted.measurements)
        for row in try modelContext.fetch(FetchDescriptor<CachedMeasurement>()) where row.syncState == .synced {
            if let remoteID = row.remoteID, measurementIDs.contains(remoteID) {
                modelContext.delete(row)
            }
        }
        let checkInIDs = Set(changes.deleted.checkIns)
        if !checkInIDs.isEmpty {
            for row in try modelContext.fetch(FetchDescriptor<CachedCheckIn>()) where row.syncState == .synced {
                if let remoteID = row.remoteID, checkInIDs.contains(remoteID) {
                    modelContext.delete(row)
                }
            }
        }
        let dayKeys = Set(changes.deleted.days.map(\.rawValue))
        for row in try modelContext.fetch(FetchDescriptor<CachedDay>())
        where row.syncState == .synced && dayKeys.contains(row.dayKey) {
            modelContext.delete(row)
        }
        _ = try upsertActivities(changes.activities)
        _ = try upsertMeasurements(changes.measurements)
        _ = try upsertDays(changes.days)
        try modelContext.save()
    }

    nonisolated private static func isWithinWindow(_ date: Date?, oldest: Date?) -> Bool {
        guard let date, let oldest else { return false }
        return date >= oldest
    }

    // MARK: Changes made in the app

    /// Renames it here at once, and queues the rename for the server. An activity that isn't
    /// cached yet (a notification for one just made on the server) is renamed all the same: the
    /// rename is queued, and a pull that brings the activity shows the new name. The name is
    /// tidied first, and a blank or too long one is refused (``ActivityName``) before anything
    /// changes.
    public func renameActivity(_ id: UUID, to name: String, onStrava: Bool, preset: Bool = false) throws {
        let name = try ActivityName.validated(name)
        let target = id
        if let row = try modelContext.fetch(
            FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == target })
        ).first {
            row.applyRename(name, preset: preset)
            row.syncState = .pendingUpdate
        }
        try enqueue(.renameActivity(activityID: id, name: name, onStrava: onStrava, preset: preset ? true : nil))
        try modelContext.save()
    }

    /// Changes it on Strava: here at once, and queued for the server. An edit already queued
    /// for it is merged with this one, so both are sent. Like renaming, it works for an activity
    /// that isn't cached yet.
    public func editActivity(_ id: UUID, _ edit: ActivityEdit) throws {
        guard !edit.isEmpty else { return }
        let key = OutboxOperation.editKey(activityID: id)
        // Every queued edit it replaces (all but the one being sent), oldest first, then this
        // one: there can be two, when one that was being sent stayed queued beside a later one.
        let descriptor = FetchDescriptor<PendingOperation>(
            predicate: #Predicate { $0.entityKey == key }, sortBy: [SortDescriptor(\.createdAt)]
        )
        var merged = ActivityEdit()
        for row in try modelContext.fetch(descriptor) where row.id != sending {
            if case let .editActivity(_, earlier) = row.operation {
                merged = merged.merged(with: earlier)
            }
        }
        merged = merged.merged(with: edit)
        let target = id
        if let row = try modelContext.fetch(
            FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == target })
        ).first {
            row.apply(edit)
            row.syncState = .pendingUpdate
        }
        try enqueue(.editActivity(activityID: id, edit: merged))
        try modelContext.save()
    }

    /// Renames and edits still queued, by activity, oldest first.
    private func queuedActivityChanges() throws -> [UUID: [OutboxOperation]] {
        let descriptor = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt)])
        var changes: [UUID: [OutboxOperation]] = [:]
        for operation in try modelContext.fetch(descriptor).compactMap(\.operation) {
            switch operation {
            case let .renameActivity(id, _, _, _), let .editActivity(id, _):
                changes[id, default: []].append(operation)
            default:
                break
            }
        }
        return changes
    }

    /// Shows queued changes on a row that has the server's values, and marks it as waiting
    /// for them. With none it's in step with the server.
    private static func show(_ operations: [OutboxOperation], on row: CachedActivity) {
        row.syncState = operations.isEmpty ? .synced : .pendingUpdate
        for operation in operations {
            switch operation {
            case let .renameActivity(_, name, _, preset):
                row.applyRename(name, preset: preset == true)
            case let .editActivity(_, edit):
                row.apply(edit)
            default:
                break
            }
        }
    }

    private func activity(_ id: UUID) throws -> CachedActivity? {
        let target = id
        return try modelContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == target })).first
    }

    /// Hides it at once, and queues the delete.
    public func deleteMeasurement(localID: UUID) throws {
        let target = localID
        guard let row = try modelContext.fetch(
            FetchDescriptor<CachedMeasurement>(predicate: #Predicate { $0.localID == target })
        ).first, let remoteID = row.remoteID else { return }
        row.syncState = .pendingDelete
        try enqueue(.deleteMeasurement(localID: localID, remoteID: remoteID))
        try modelContext.save()
    }

    public func deleteDay(_ day: DayKey) throws {
        let key = day.rawValue
        guard let row = try modelContext.fetch(
            FetchDescriptor<CachedDay>(predicate: #Predicate { $0.dayKey == key })
        ).first else { return }
        row.syncState = .pendingDelete
        try enqueue(.deleteDay(day: day))
        try modelContext.save()
    }

    /// Queues an operation, replacing any earlier one for the same thing (two renames offline
    /// send only the last).
    func enqueue(_ operation: OutboxOperation) throws {
        try removeOperations(forKey: operation.entityKey)
        modelContext.insert(try PendingOperation(operation: operation))
    }

    func removeOperations(forKey key: String) throws {
        let matching = try modelContext.fetch(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.entityKey == key })
        )
        for operation in matching where operation.id != sending {
            modelContext.delete(operation)
        }
    }

    // MARK: The outbox

    public func pendingOperations() throws -> [QueuedOperation] {
        let descriptor = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt)])
        return try modelContext.fetch(descriptor).compactMap { row in
            row.operation.map {
                QueuedOperation(id: row.id, operation: $0, attempts: row.attempts, nextAttemptAt: row.nextAttemptAt)
            }
        }
    }

    /// The changes waiting, oldest first, for a bug report: what kind each is, its tries and
    /// its last error. Not what they change (names, ids), which the report doesn't need.
    public func outboxDiagnostics() throws -> [String] {
        let descriptor = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt)])
        return try modelContext.fetch(descriptor).map { row in
            let kind = row.operation?.kind ?? "unreadable"
            var line = "\(kind), queued \(row.createdAt.formatted(.iso8601)), \(row.attempts) failed tries"
            if let error = row.lastError { line += ", last error: \(Redaction.hideDetails(error))" }
            if let next = row.nextAttemptAt { line += ", next try \(next.formatted(.iso8601))" }
            return line
        }
    }

    /// Marks it as being sent and returns it as it is now, or nil if it was replaced since it was
    /// read (a newer change to the same thing): the engine skips it, and sends the newer one.
    /// What's sent is read here, not when the queue was: a change to an injury replaces one
    /// already queued in place (keeping its turn), which may happen after the engine read it.
    public func beginSending(_ operationID: UUID) throws -> OutboxOperation? {
        let target = operationID
        guard let row = try modelContext.fetch(FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })).first,
              let operation = row.operation
        else { return nil }
        sending = operationID
        return operation
    }

    /// Done sending it, however it went.
    public func endSending() {
        sending = nil
    }

    public func pendingCount() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<PendingOperation>())
    }

    /// The server took it: store what it answered, and drop the operation.
    public func complete(_ operationID: UUID, outcome: OperationOutcome) throws {
        try deleteOperation(operationID)
        switch outcome {
        case let .renamed(dto), let .edited(dto):
            if let row = try activity(dto.id) {
                // Store the server's answer, then show again what's still queued for it: a
                // newer rename or edit made while this one was being sent, or the other kind.
                row.update(from: dto)
                Self.show(try queuedActivityChanges()[dto.id] ?? [], on: row)
            }
        case let .deletedMeasurement(localID):
            if let row = try measurement(localID: localID) {
                modelContext.delete(row)
            }
        case let .deletedDay(day):
            let key = day.rawValue
            for row in try modelContext.fetch(FetchDescriptor<CachedDay>(predicate: #Predicate { $0.dayKey == key })) {
                modelContext.delete(row)
            }
        case let .rotationSet(rules):
            try completeRotation(rules)
        case let .preferencesUpdated(dto):
            try completePreferences(dto)
        default:
            try completeProfile(outcome)
        }
        try modelContext.save()
    }

    /// The server refused it for good: undo it here, drop it, and say so in a ``SyncIssue``.
    /// `activityGone`: the server has no such activity (a `404`): a rename or edit of it removes
    /// the row rather than putting it back.
    public func fail(_ operationID: UUID, message: String, activityGone: Bool = false) throws {
        let target = operationID
        guard let row = try modelContext.fetch(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })
        ).first else { return }
        let operation = row.operation
        modelContext.delete(row)
        switch operation {
        case let .renameActivity(activityID, name, _, _):
            try settle(activityID, gone: activityGone)
            modelContext.insert(SyncIssue(message: "Couldn't rename to “\(name)”: \(message)"))
        case let .editActivity(activityID, _):
            try settle(activityID, gone: activityGone)
            modelContext.insert(SyncIssue(message: "Couldn't change an activity: \(message)"))
        case let .deleteMeasurement(localID, _):
            if let measurement = try measurement(localID: localID) {
                measurement.syncState = .synced
            }
            modelContext.insert(SyncIssue(message: "Couldn't delete a measurement: \(message)"))
        case let .deleteDay(day):
            let key = day.rawValue
            for cached in try modelContext.fetch(FetchDescriptor<CachedDay>(predicate: #Predicate { $0.dayKey == key })) {
                cached.syncState = .synced
            }
            modelContext.insert(SyncIssue(message: "Couldn't delete \(day.rawValue): \(message)"))
        case .updateGear, .setRotation, .updatePreferences:
            try failSetting(operation, message: message)
        case let .some(operation):
            // Injuries say nothing of what they're about: they're health information.
            modelContext.insert(SyncIssue(message: try failInjury(operation) + ": \(message)"))
        case nil:
            modelContext.insert(SyncIssue(message: message))
        }
        try modelContext.save()
    }

    /// After a refused change: the row waits only for what's still queued for it. Once nothing
    /// is, the next pull puts the server's values back.
    /// `gone`: the server has no such activity, so the row goes.
    private func settle(_ activityID: UUID, gone: Bool = false) throws {
        guard let row = try activity(activityID) else { return }
        if gone {
            modelContext.delete(row)
            return
        }
        let queued = try queuedActivityChanges()[activityID] ?? []
        row.syncState = queued.isEmpty ? .synced : .pendingUpdate
    }

    /// It failed but may work later: count the attempt, and keep it until `nextAttemptAt` (nil:
    /// whenever the next sync comes).
    public func recordAttempt(_ operationID: UUID, error: String, nextAttemptAt: Date? = nil) throws {
        let target = operationID
        if let row = try modelContext.fetch(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })
        ).first {
            row.attempts += 1
            row.lastError = error
            row.nextAttemptAt = nextAttemptAt
            try modelContext.save()
        }
    }

    /// What the sync problems say, newest first, for a bug report: as Settings › Sync shows
    /// them, but without what each change was about (a name, a day; ``Redaction/hideDetails(_:)``).
    public func issueMessages() throws -> [String] {
        let descriptor = FetchDescriptor<SyncIssue>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return try modelContext.fetch(descriptor).map { Redaction.hideDetails($0.message) }
    }

    public func dismissIssues() throws {
        try modelContext.delete(model: SyncIssue.self)
        try modelContext.save()
    }

    /// Forgets everything: on log out, so the next user starts empty.
    public func wipe() throws {
        for model in TerminatorStore.CurrentSchema.models {
            try deleteAll(model)
        }
        try modelContext.save()
    }

    private func deleteAll<Model: PersistentModel>(_ type: Model.Type) throws {
        try modelContext.delete(model: type)
    }

    func deleteOperation(_ id: UUID) throws {
        let target = id
        for row in try modelContext.fetch(FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })) {
            modelContext.delete(row)
        }
    }

    private func measurement(localID: UUID) throws -> CachedMeasurement? {
        let target = localID
        return try modelContext.fetch(
            FetchDescriptor<CachedMeasurement>(predicate: #Predicate { $0.localID == target })
        ).first
    }
}
