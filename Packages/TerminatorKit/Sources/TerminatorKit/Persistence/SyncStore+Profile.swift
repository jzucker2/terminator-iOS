import Foundation
import SwiftData

// Gear, injuries and check-ins: the Profile tab's. Like activities, a change shows here at once
// and waits in the outbox; a pull never loses one still queued.
extension SyncStore {
    // MARK: Gear

    /// Stores all the user's gear (`GET /gear` sends it all), with the settings still queued shown
    /// on top.
    public func applyGear(_ dtos: [GearDTO]) throws {
        var byID = Dictionary(
            try modelContext.fetch(FetchDescriptor<CachedGear>()).map { ($0.gearID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for dto in dtos {
            if let row = byID.removeValue(forKey: dto.id) {
                row.update(from: dto)
            } else {
                modelContext.insert(CachedGear(dto: dto))
            }
        }
        for row in byID.values where row.syncState == .synced {
            modelContext.delete(row)
        }
        try showQueuedGear()
        try modelContext.save()
    }

    /// Changes one of the user's settings for an item of gear: here at once, and queued.
    public func changeGear(_ id: String, _ change: GearChange) throws {
        let target = id
        guard try modelContext.fetchCount(FetchDescriptor<CachedGear>(predicate: #Predicate { $0.gearID == target })) > 0
        else { return }
        try enqueue(.updateGear(gearID: id, change: change))
        try showQueuedGear()  // with the rest, so the other defaults of its kind follow
        try modelContext.save()
    }

    /// The server took a setting: its answer, then what's still queued on top. A new default
    /// replaced any other of its kind there, so it does here too.
    func completeGear(_ dto: GearDTO) throws {
        let rows = try modelContext.fetch(FetchDescriptor<CachedGear>())
        if let row = rows.first(where: { $0.gearID == dto.id }) {
            row.update(from: dto)
        }
        if dto.localDefault {
            for other in rows where other.kind == dto.kind && other.gearID != dto.id {
                other.serverLocalDefault = false
            }
        }
        try showQueuedGear()
    }

    /// Shows the server's settings with the queued ones on top, oldest first (so one replaced or
    /// refused leaves nothing behind), marks what's waiting, and works out each kind's default
    /// as the server does: the user's if they set one, otherwise Strava's.
    func showQueuedGear() throws {
        let rows = try modelContext.fetch(FetchDescriptor<CachedGear>())
        let byID = Dictionary(rows.map { ($0.gearID, $0) }, uniquingKeysWith: { first, _ in first })
        rows.forEach { $0.showServerSettings() }
        var waiting: Set<String> = []
        for case let .updateGear(id, change) in try pendingOperations().map(\.operation) {
            guard let row = byID[id] else { continue }
            waiting.insert(id)
            row.apply(change)
            if change == .localDefault(true) {
                for other in rows where other.kind == row.kind && other !== row {
                    other.localDefault = false
                }
            }
        }
        for row in rows {
            row.syncState = waiting.contains(row.gearID) ? .pendingUpdate : .synced
            let local = rows.first { $0.kind == row.kind && $0.localDefault }
            row.isDefault = local.map { $0 === row } ?? (row.primary == true)
        }
    }

    // MARK: Injuries pulled

    /// The injuries whose check-ins need fetching (`GET /injuries/{id}`): current ones, and any
    /// whose latest check-in isn't the one cached. One without check-ins needs none.
    public func injuriesNeedingCheckIns(_ dtos: [InjuryDTO]) throws -> [UUID] {
        let injuries = try modelContext.fetch(FetchDescriptor<CachedInjury>())
        let checkIns = try modelContext.fetch(FetchDescriptor<CachedCheckIn>())
        return dtos.compactMap { dto in
            guard let last = dto.lastCheckIn else { return nil }
            if dto.endedOn == nil { return dto.id }
            guard let row = injuries.first(where: { $0.remoteID == dto.id }) else { return dto.id }
            let latest = checkIns
                .filter { $0.injuryLocalID == row.localID && $0.remoteID != nil }
                .max { ($0.checkedOn, $0.createdAt) < ($1.checkedOn, $1.createdAt) }
            return latest?.remoteID == last.id ? nil : dto.id
        }
    }

    /// Stores the user's injuries, and the check-ins of those in `checkIns` (by server id; one
    /// without check-ins has none). Those not there keep the check-ins cached. Rows with a change
    /// still queued keep it, and ones made here and not sent yet stay.
    public func applyInjuries(_ dtos: [InjuryDTO], checkIns: [UUID: [CheckInDTO]]) throws {
        let existing = try modelContext.fetch(FetchDescriptor<CachedInjury>())
        var byRemoteID: [UUID: CachedInjury] = [:]
        for row in existing {
            if let remoteID = row.remoteID { byRemoteID[remoteID] = row }
        }
        let unsent = Self.byClientID(existing.filter { $0.remoteID == nil }, \.localID)
        let added = try dropStoredAdds(dtos.map(\.clientID), key: OutboxOperation.injuryKey)
        for dto in dtos {
            let row: CachedInjury
            // Added here, stored, and its answer lost: it's this one, with any change still queued.
            let made = dto.clientID.flatMap { unsent[$0] }
            if let cached = byRemoteID.removeValue(forKey: dto.id) ?? made {
                row = cached
                row.remoteID = dto.id
                if row.syncState == .pendingCreate, added.contains(row.localID) {
                    let change = OutboxOperation.injuryKey(row.localID) + "update"
                    row.syncState = try operations(withPrefix: change).isEmpty ? .synced : .pendingUpdate
                }
                if row.syncState == .synced {
                    row.apply(dto.fields)
                    row.createdAt = dto.createdAt
                }
            } else {
                row = CachedInjury(localID: dto.id, remoteID: dto.id, fields: dto.fields, createdAt: dto.createdAt, syncState: .synced)
                modelContext.insert(row)
            }
            if dto.lastCheckIn == nil {
                try applyCheckIns([], injuryLocalID: row.localID)
            } else if let list = checkIns[dto.id] {
                try applyCheckIns(list, injuryLocalID: row.localID)
            }
        }
        for row in byRemoteID.values where row.syncState == .synced {
            try deleteInjuryRow(row)
        }
        try modelContext.save()
    }

    /// Check-ins from `/changes` (the server's 0.66.0): each stored by id under its injury, the
    /// rest left as they are. One may come twice (the cursor's look-back), and one of an injury
    /// that isn't cached is of one deleted since: its check-ins went with it.
    public func applyCheckInChanges(_ changes: [CheckInChangeDTO]) throws {
        guard !changes.isEmpty else { return }
        var injuries: [UUID: UUID] = [:]
        for row in try modelContext.fetch(FetchDescriptor<CachedInjury>()) {
            if let remoteID = row.remoteID { injuries[remoteID] = row.localID }
        }
        for (injuryID, added) in Dictionary(grouping: changes, by: \.injuryID) {
            guard let localID = injuries[injuryID] else { continue }
            try applyCheckIns(added.map(\.checkIn), injuryLocalID: localID, whole: false)
        }
        try modelContext.save()
    }

    /// `whole`: `dtos` are all the injury's check-ins, so cached ones not there (and synced) go.
    private func applyCheckIns(_ dtos: [CheckInDTO], injuryLocalID: UUID, whole: Bool = true) throws {
        var byRemoteID: [UUID: CachedCheckIn] = [:]
        let rows = try checkIns(of: injuryLocalID)
        for row in rows {
            if let remoteID = row.remoteID { byRemoteID[remoteID] = row }
        }
        let unsent = Self.byClientID(rows.filter { $0.remoteID == nil }, \.localID)
        let added = try dropStoredAdds(dtos.map(\.clientID)) { OutboxOperation.checkInKey(injury: injuryLocalID, $0) }
        for dto in dtos {
            let made = dto.clientID.flatMap { unsent[$0] }  // as for an injury: its add's answer was lost
            if let row = byRemoteID.removeValue(forKey: dto.id) ?? made {
                row.remoteID = dto.id
                if row.syncState == .pendingCreate, added.contains(row.localID) { row.syncState = .synced }
                if row.syncState == .synced { row.update(from: dto) }
            } else {
                modelContext.insert(CachedCheckIn(dto: dto, injuryLocalID: injuryLocalID))
            }
        }
        guard whole else { return }
        for row in byRemoteID.values where row.syncState == .synced {
            modelContext.delete(row)
        }
    }

    // MARK: Injuries changed here

    /// Adds it here at once and queues it; returns its local id. Checked first (``InjuryRules``).
    /// Asked again with the same id (Save tapped twice), it's already here: nothing more is added.
    @discardableResult
    public func addInjury(_ fields: InjuryFields, localID: UUID = UUID(), today: DayKey = DayKey(date: .now)) throws -> UUID {
        if try isStored(#Predicate<CachedInjury> { $0.localID == localID }) { return localID }
        let tidy = try InjuryRules.validated(fields, today: today)
        try saveAdd {
            modelContext.insert(CachedInjury(localID: localID, remoteID: nil, fields: tidy, createdAt: .now, syncState: .pendingCreate))
            try enqueue(.addInjury(localID: localID, fields: tidy))
        }
        return localID
    }

    /// Changes it here at once, and queues the change. One not sent yet keeps its queued add as
    /// it is, the change sent after it: an add whose answer was lost is found again by what it
    /// first sent (`SyncEngine`), so that mustn't change. A change already queued (and not being
    /// sent) is replaced where it is, keeping its place: a check-in queued after it may depend on
    /// it (a start moved earlier), and must still be sent after it. It takes the place of the
    /// oldest such change, as new (no failed tries), and any later ones go: one may have been
    /// queued beside the oldest while that was being sent, and must not follow with older details.
    public func updateInjury(_ localID: UUID, _ fields: InjuryFields, today: DayKey = DayKey(date: .now)) throws {
        guard let row = try injury(localID) else { return }
        let first = try checkIns(of: localID).filter { $0.syncState != .pendingDelete }.compactMap(\.day).min()
        let tidy = try InjuryRules.validated(fields, firstCheckIn: first, today: today)
        row.apply(tidy)
        if row.syncState != .pendingCreate { row.syncState = .pendingUpdate }
        let change = OutboxOperation.updateInjury(localID: localID, fields: tidy)
        let queued = try operations(withPrefix: change.entityKey).filter { $0.entityKey == change.entityKey && $0.id != sending }
        if let oldest = queued.first {
            oldest.payload = try JSONCoding.makeEncoder().encode(change)  // the engine reads it as it sends
            oldest.attempts = 0
            oldest.lastError = nil
            oldest.nextAttemptAt = nil  // a new change: tried at once
            queued.dropFirst().forEach(modelContext.delete)
        } else {
            try enqueue(change)
        }
        try modelContext.save()
    }

    /// Hides it at once and queues the delete, dropping what's still queued for it. One that was
    /// never sent just goes.
    public func deleteInjury(_ localID: UUID) throws {
        guard let row = try injury(localID) else { return }
        let queued = try operations(withPrefix: OutboxOperation.injuryKey(localID))
        let addStays = dropQueued(queued, butAdd: OutboxOperation.injuryKey(localID) + "add")
        if row.remoteID == nil && !addStays {
            try deleteInjuryRow(row)
        } else {
            row.syncState = .pendingDelete
            try enqueue(.deleteInjury(localID: localID))
        }
        try modelContext.save()
    }

    /// Adds a check-in here at once and queues it; returns its local id. As for an injury, the same
    /// id again adds nothing.
    @discardableResult
    public func checkIn(
        _ injuryLocalID: UUID, _ fields: CheckInFields, localID: UUID = UUID(), today: DayKey = DayKey(date: .now)
    ) throws -> UUID {
        if try isStored(#Predicate<CachedCheckIn> { $0.localID == localID }) { return localID }
        guard let injury = try injury(injuryLocalID), let started = injury.startDay else {
            throw InjuryRules.Problem(message: "That injury is gone.")
        }
        let tidy = try InjuryRules.validated(fields, startedOn: started, today: today)
        try saveAdd {
            modelContext.insert(CachedCheckIn(
                localID: localID, remoteID: nil, injuryLocalID: injuryLocalID, fields: tidy, createdAt: .now, syncState: .pendingCreate
            ))
            try enqueue(.addCheckIn(injuryLocalID: injuryLocalID, localID: localID, fields: tidy))
        }
        return localID
    }

    /// Hides it at once and queues the delete. One that was never sent just goes.
    public func deleteCheckIn(_ localID: UUID) throws {
        guard let row = try checkIn(localID) else { return }
        let queued = try operations(withPrefix: OutboxOperation.checkInKey(injury: row.injuryLocalID, localID))
        let addStays = dropQueued(queued, butAdd: OutboxOperation.checkInKey(injury: row.injuryLocalID, localID) + "add")
        if row.remoteID == nil && !addStays {
            modelContext.delete(row)
        } else {
            row.syncState = .pendingDelete
            try enqueue(.deleteCheckIn(injuryLocalID: row.injuryLocalID, localID: localID))
        }
        try modelContext.save()
    }

    /// The server ids a queued change needs when it's sent: nil while (or if never) added.
    public func injuryRemoteID(_ localID: UUID) throws -> UUID? {
        try injury(localID)?.remoteID
    }

    /// The server ids already cached: an injury or check-in on the server that isn't one of
    /// these may be an earlier try at an add whose answer was lost.
    public func checkInRemoteID(_ localID: UUID) throws -> UUID? {
        let target = localID
        return try modelContext.fetch(FetchDescriptor<CachedCheckIn>(predicate: #Predicate { $0.localID == target })).first?.remoteID
    }

    // MARK: Answers and refusals

    /// Gear, injuries and check-ins the server took.
    func completeProfile(_ outcome: OperationOutcome) throws {
        switch outcome {
        case let .gearUpdated(dto):
            try completeGear(dto)
        case let .checkInAdded(localID, dto):
            guard let row = try checkIn(localID) else { return }
            row.update(from: dto)
            if row.syncState == .pendingCreate { row.syncState = .synced }
        case let .checkInDeleted(localID):
            if let row = try checkIn(localID) { modelContext.delete(row) }
        default:
            try completeInjury(outcome)
        }
    }

    private func completeInjury(_ outcome: OperationOutcome) throws {
        switch outcome {
        case let .injuryAdded(localID, dto):
            guard let row = try injury(localID) else { return }
            row.remoteID = dto.id
            if row.syncState == .pendingCreate {
                let updateKey = OutboxOperation.updateInjury(localID: localID, fields: dto.fields).entityKey
                if try operations(withPrefix: updateKey).isEmpty {
                    row.apply(dto.fields)
                    row.createdAt = dto.createdAt
                    row.syncState = .synced
                } else {
                    row.syncState = .pendingUpdate
                }
            }
        case let .injuryUpdated(localID, dto):
            guard let row = try injury(localID), row.syncState == .pendingUpdate else { return }
            if try operations(withPrefix: OutboxOperation.updateInjury(localID: localID, fields: dto.fields).entityKey).isEmpty {
                row.apply(dto.fields)
                row.syncState = .synced
            }
        case let .injuryDeleted(localID):
            if let row = try injury(localID) { try deleteInjuryRow(row) }
        default:
            break
        }
    }

    /// Undoes a refused change to an injury or check-in, and says what it was (not what it's
    /// about). One that was never added goes, with everything queued for it.
    func failInjury(_ operation: OutboxOperation) throws -> String {
        switch operation {
        case let .addInjury(localID, _):
            for queued in try operations(withPrefix: OutboxOperation.injuryKey(localID)) where queued.id != sending {
                modelContext.delete(queued)
            }
            if let row = try injury(localID) { try deleteInjuryRow(row) }
            return "Couldn't add an injury"
        case let .updateInjury(localID, fields):
            // The next pull puts the server's back, unless a newer change is still queued.
            let newer = try operations(withPrefix: OutboxOperation.updateInjury(localID: localID, fields: fields).entityKey)
            if let row = try injury(localID), row.syncState == .pendingUpdate, newer.isEmpty { row.syncState = .synced }
            return "Couldn't change an injury"
        case let .deleteInjury(localID):
            // It's back, as the server has it: what was dropped with the delete is taken back too
            // (check-ins made here go, ones deleted here return; the next pull restores the rest).
            if let row = try injury(localID) { row.syncState = .synced }
            try takeBackCheckIns(of: localID)
            return "Couldn't delete an injury"
        default:
            return try failCheckIn(operation)
        }
    }

    /// After a refused delete of their injury: check-ins made here go (their adds went with the
    /// delete), and ones deleted here are back.
    private func takeBackCheckIns(of injuryLocalID: UUID) throws {
        for checkIn in try checkIns(of: injuryLocalID) {
            if checkIn.remoteID == nil {
                modelContext.delete(checkIn)
            } else if checkIn.syncState == .pendingDelete {
                checkIn.syncState = .synced
            }
        }
    }

    private func failCheckIn(_ operation: OutboxOperation) throws -> String {
        switch operation {
        case let .addCheckIn(_, localID, _):
            if let row = try checkIn(localID) { modelContext.delete(row) }
            return "Couldn't add a check-in"
        case let .deleteCheckIn(_, localID):
            if let row = try checkIn(localID) { row.syncState = .synced }
            return "Couldn't delete a check-in"
        default:
            return "Couldn't send a change"
        }
    }

    // MARK: Helpers

    private func injury(_ localID: UUID) throws -> CachedInjury? {
        let target = localID
        return try modelContext.fetch(FetchDescriptor<CachedInjury>(predicate: #Predicate { $0.localID == target })).first
    }

    private func checkIn(_ localID: UUID) throws -> CachedCheckIn? {
        let target = localID
        return try modelContext.fetch(FetchDescriptor<CachedCheckIn>(predicate: #Predicate { $0.localID == target })).first
    }

    private func checkIns(of injuryLocalID: UUID) throws -> [CachedCheckIn] {
        let target = injuryLocalID
        return try modelContext.fetch(FetchDescriptor<CachedCheckIn>(predicate: #Predicate { $0.injuryLocalID == target }))
    }

    private func deleteInjuryRow(_ row: CachedInjury) throws {
        for checkIn in try checkIns(of: row.localID) {
            modelContext.delete(checkIn)
        }
        modelContext.delete(row)
    }

    /// Queued operations whose key starts with `prefix`, oldest first.
    /// Rows not sent yet by the client id their add sends (their local id).
    static func byClientID<Row>(_ rows: [Row], _ localID: KeyPath<Row, UUID>) -> [String: Row] {
        Dictionary(rows.map { ($0[keyPath: localID].uuidString, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func operations(withPrefix prefix: String) throws -> [PendingOperation] {
        let descriptor = FetchDescriptor<PendingOperation>(
            predicate: #Predicate { $0.entityKey.starts(with: prefix) }, sortBy: [SortDescriptor(\.createdAt)]
        )
        return try modelContext.fetch(descriptor)
    }
}
