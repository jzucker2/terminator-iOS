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
        try modelContext.save()
    }

    /// Stores activities from the server. `complete`: these are all of them, so any other synced
    /// row was deleted there. Otherwise only rows as new as the oldest one sent are checked.
    /// Rows with a change still queued keep it.
    public func applyActivities(_ dtos: [ActivityDTO], complete: Bool) throws {
        let existing = try modelContext.fetch(FetchDescriptor<CachedActivity>())
        var byID = Dictionary(existing.map { ($0.remoteID, $0) }, uniquingKeysWith: { first, _ in first })
        let queuedNames = try queuedRenames()
        for dto in dtos {
            if let row = byID.removeValue(forKey: dto.id) {
                if row.syncState == .synced {
                    row.update(from: dto)
                }
            } else {
                let row = CachedActivity(dto: dto)
                if let name = queuedNames[dto.id] {
                    // Renamed (from a notification) before it was ever pulled: show the new name.
                    row.displayName = name
                    row.isGenericName = false
                    row.syncState = .pendingUpdate
                }
                modelContext.insert(row)
            }
        }
        let oldest = dtos.compactMap(\.startDate).min()
        for row in byID.values where row.syncState == .synced {
            if complete || Self.isWithinWindow(row.startDate, oldest: oldest) {
                modelContext.delete(row)
            }
        }
        try modelContext.save()
    }

    public func applyMeasurements(_ dtos: [MeasurementDTO], complete: Bool) throws {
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
        let oldest = dtos.map(\.measuredAt).min()
        for row in byRemoteID.values where row.syncState == .synced {
            if complete || Self.isWithinWindow(row.measuredAt, oldest: oldest) {
                modelContext.delete(row)
            }
        }
        try modelContext.save()
    }

    public func applyDays(_ dtos: [DayDTO], complete: Bool) throws {
        let existing = try modelContext.fetch(FetchDescriptor<CachedDay>())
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
        let oldest = dtos.map(\.day).min()
        for row in byKey.values where row.syncState == .synced {
            if complete || (oldest.map { row.dayKey >= $0.rawValue } ?? false) {
                modelContext.delete(row)
            }
        }
        try modelContext.save()
    }

    nonisolated private static func isWithinWindow(_ date: Date?, oldest: Date?) -> Bool {
        guard let date, let oldest else { return false }
        return date >= oldest
    }

    // MARK: Changes made in the app

    /// Renames it here at once, and queues the rename for the server. An activity that isn't
    /// cached yet (a notification for one just made on the server) is renamed all the same: the
    /// rename is queued, and a pull that brings the activity shows the new name.
    public func renameActivity(_ id: UUID, to name: String, onStrava: Bool) throws {
        let target = id
        if let row = try modelContext.fetch(
            FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == target })
        ).first {
            row.displayName = name
            row.isGenericName = false
            row.syncState = .pendingUpdate
        }
        try enqueue(.renameActivity(activityID: id, name: name, onStrava: onStrava))
        try modelContext.save()
    }

    /// The names of renames still queued, by activity.
    private func queuedRenames() throws -> [UUID: String] {
        var names: [UUID: String] = [:]
        for row in try modelContext.fetch(FetchDescriptor<PendingOperation>()) {
            if case let .renameActivity(id, name, _) = row.operation {
                names[id] = name
            }
        }
        return names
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
    private func enqueue(_ operation: OutboxOperation) throws {
        try removeOperations(forKey: operation.entityKey)
        modelContext.insert(try PendingOperation(operation: operation))
    }

    private func removeOperations(forKey key: String) throws {
        let matching = try modelContext.fetch(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.entityKey == key })
        )
        for operation in matching {
            modelContext.delete(operation)
        }
    }

    // MARK: The outbox

    public func pendingOperations() throws -> [QueuedOperation] {
        let descriptor = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt)])
        return try modelContext.fetch(descriptor).compactMap { row in
            row.operation.map { QueuedOperation(id: row.id, operation: $0, attempts: row.attempts) }
        }
    }

    /// The changes waiting, oldest first, for a bug report: what kind each is, its tries and
    /// its last error. Not what they change (names, ids), which the report doesn't need.
    public func outboxDiagnostics() throws -> [String] {
        let descriptor = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt)])
        return try modelContext.fetch(descriptor).map { row in
            let kind = switch row.operation {
            case .renameActivity: "rename an activity"
            case .deleteMeasurement: "delete a measurement"
            case .deleteDay: "delete a day's totals"
            case nil: "unreadable"
            }
            var line = "\(kind), queued \(row.createdAt.formatted(.iso8601)), \(row.attempts) failed tries"
            if let error = row.lastError { line += ", last error: \(Redaction.hideDetails(error))" }
            return line
        }
    }

    public func pendingCount() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<PendingOperation>())
    }

    /// The server took it: store what it answered, and drop the operation.
    public func complete(_ operationID: UUID, outcome: OperationOutcome) throws {
        try deleteOperation(operationID)
        switch outcome {
        case let .renamed(dto):
            let target = dto.id
            if let row = try modelContext.fetch(
                FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == target })
            ).first {
                // A newer rename may have been queued while this one was being sent: keep its
                // name on show until it's sent too.
                let newer = hasOperation(forKey: OutboxOperation.renameKey(activityID: dto.id))
                let shown = row.displayName
                row.update(from: dto)
                if newer {
                    row.displayName = shown
                    row.isGenericName = false
                    row.syncState = .pendingUpdate
                } else {
                    row.syncState = .synced
                }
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
        }
        try modelContext.save()
    }

    /// The server refused it for good: undo it here, drop it, and say so in a ``SyncIssue``.
    public func fail(_ operationID: UUID, message: String) throws {
        let target = operationID
        guard let row = try modelContext.fetch(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })
        ).first else { return }
        let operation = row.operation
        modelContext.delete(row)
        switch operation {
        case let .renameActivity(activityID, name, _):
            if let activity = try modelContext.fetch(
                FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == activityID })
            ).first {
                activity.syncState = .synced  // the next pull puts the server's name back
            }
            modelContext.insert(SyncIssue(message: "Couldn't rename to “\(name)”: \(message)"))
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
        case nil:
            modelContext.insert(SyncIssue(message: message))
        }
        try modelContext.save()
    }

    /// It failed but may work later: count the attempt and keep it.
    public func recordAttempt(_ operationID: UUID, error: String) throws {
        let target = operationID
        if let row = try modelContext.fetch(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })
        ).first {
            row.attempts += 1
            row.lastError = error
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
        for model in SchemaV1.models {
            try deleteAll(model)
        }
        try modelContext.save()
    }

    private func deleteAll<Model: PersistentModel>(_ type: Model.Type) throws {
        try modelContext.delete(model: type)
    }

    private func deleteOperation(_ id: UUID) throws {
        let target = id
        for row in try modelContext.fetch(FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })) {
            modelContext.delete(row)
        }
    }

    private func hasOperation(forKey key: String) -> Bool {
        let count = try? modelContext.fetchCount(
            FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.entityKey == key })
        )
        return (count ?? 0) > 0
    }

    private func measurement(localID: UUID) throws -> CachedMeasurement? {
        let target = localID
        return try modelContext.fetch(
            FetchDescriptor<CachedMeasurement>(predicate: #Predicate { $0.localID == target })
        ).first
    }
}
