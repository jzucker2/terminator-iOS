import Foundation
import SwiftData

// Measurements: pulled from the server, added by hand and deleted. One added here waits in the
// outbox like an injury does, and a pull never loses it.
extension SyncStore {
    // MARK: Pulled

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

    /// Stores these as the server has them, and returns the cached rows that weren't among them.
    func upsertMeasurements(_ dtos: [MeasurementDTO]) throws -> [UUID: CachedMeasurement] {
        let existing = try modelContext.fetch(FetchDescriptor<CachedMeasurement>())
        var byRemoteID: [UUID: CachedMeasurement] = [:]
        var unsent: [String: CachedMeasurement] = [:]
        for row in existing {
            if let remoteID = row.remoteID { byRemoteID[remoteID] = row } else { unsent[row.localID.uuidString] = row }
        }
        let added = try dropStoredAdds(dtos.map(\.clientID)) { OutboxOperation.measurementKey(localID: $0) + ":" }
        for dto in dtos {
            // Added here, stored, and its answer lost: it's this one.
            let made = dto.clientID.flatMap { unsent[$0] }
            if let row = byRemoteID.removeValue(forKey: dto.id) ?? made {
                row.remoteID = dto.id
                if row.syncState == .pendingCreate, added.contains(row.localID) { row.syncState = .synced }
                if row.syncState == .synced {
                    row.update(from: dto)
                }
            } else {
                modelContext.insert(CachedMeasurement(dto: dto))
            }
        }
        return byRemoteID
    }

    // MARK: Changed here

    /// Adds it here at once and queues it; returns its local id. Checked first
    /// (``NewMeasurement/validate(now:)``). Asked again with the same id (Save tapped twice), it's
    /// already here: nothing more is added.
    @discardableResult
    public func addMeasurement(_ measurement: NewMeasurement, localID: UUID = UUID(), now: Date = .now) throws -> UUID {
        if try isStored(#Predicate<CachedMeasurement> { $0.localID == localID }) { return localID }
        try measurement.validate(now: now)
        try saveAdd {
            modelContext.insert(CachedMeasurement(
                localID: localID, remoteID: nil, kind: measurement.kind.rawValue, value: measurement.storedValue,
                unit: measurement.kind.storedUnit, measuredAt: measurement.measuredAt, source: "manual", sourceName: nil,
                syncState: .pendingCreate
            ))
            try enqueue(.addMeasurement(localID: localID, measurement: measurement))
        }
        return localID
    }

    /// Hides it at once, and queues the delete. One that was never sent just goes, with its add.
    public func deleteMeasurement(localID: UUID) throws {
        guard let row = try measurement(localID: localID) else { return }
        let addKey = OutboxOperation.addMeasurementKey(localID: localID)
        let adds = try modelContext.fetch(FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.entityKey == addKey }))
        // One that stays: the delete follows it, and finds its server id then.
        let addStays = dropQueued(adds, butAdd: addKey)
        if row.remoteID == nil, !addStays {
            modelContext.delete(row)
        } else {
            row.syncState = .pendingDelete
            try enqueue(.deleteMeasurement(localID: localID, remoteID: row.remoteID))
        }
        try modelContext.save()
    }

    /// The server id a queued delete needs when it's sent: nil while (or if never) added.
    public func measurementRemoteID(_ localID: UUID) throws -> UUID? {
        try measurement(localID: localID)?.remoteID
    }

    // MARK: Answers and refusals

    func completeMeasurement(_ outcome: OperationOutcome) throws {
        switch outcome {
        case let .measurementAdded(localID, dto):
            guard let row = try measurement(localID: localID) else { return }
            row.remoteID = dto.id
            // One deleted while it was being sent stays hidden: its delete is next.
            if row.syncState == .pendingCreate {
                row.update(from: dto)
                row.syncState = .synced
            }
        case let .deletedMeasurement(localID):
            if let row = try measurement(localID: localID) { modelContext.delete(row) }
        default:
            break
        }
    }

    /// Undoes a refused change to a measurement, and says what it was (not its value).
    func failMeasurement(_ operation: OutboxOperation) throws -> String {
        guard case let .deleteMeasurement(localID, _) = operation else {
            if case let .addMeasurement(localID, _) = operation {
                // With a delete queued behind it, if it was deleted while it was being sent.
                try removeOperations(forKey: OutboxOperation.measurementKey(localID: localID))
                if let row = try measurement(localID: localID) { modelContext.delete(row) }
            }
            return "Couldn't add a measurement"
        }
        try measurement(localID: localID)?.syncState = .synced
        return "Couldn't delete a measurement"
    }

    private func measurement(localID: UUID) throws -> CachedMeasurement? {
        let target = localID
        return try modelContext.fetch(
            FetchDescriptor<CachedMeasurement>(predicate: #Predicate { $0.localID == target })
        ).first
    }
}
