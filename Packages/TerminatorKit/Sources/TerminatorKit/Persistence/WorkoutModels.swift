import Foundation
import SwiftData

/// A workout logged by hand, with changes not sent yet (SchemaV19).
@Model
public final class CachedWorkout {
    /// This row's own id, and its `client_id` for one made here. A pulled one's is its server id.
    @Attribute(.unique) public var localID: UUID
    public var remoteID: UUID?
    /// The day it was done, as ``DayKey/rawValue``.
    public var dayKey: String
    public var createdAt: Date
    public var activityID: UUID?
    /// The ``WorkoutFields`` shown, as JSON.
    public var fieldsData: Data
    /// The server's ``WorkoutDTO``, as JSON: what shows again when a change is refused. Of
    /// one refused, what was first sent (``refuse(_:sent:)``). Nil for one never sent.
    public var serverData: Data?
    /// Why the server refused to add it. It's kept, to be put right and saved again.
    public var refusal: String?
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var fields: WorkoutFields {
        (try? JSONCoding.makeDecoder().decode(WorkoutFields.self, from: fieldsData))
            ?? WorkoutFields(doneOn: DayKey(rawValue: dayKey) ?? DayKey(date: createdAt), activityID: activityID)
    }

    init(localID: UUID, fields: WorkoutFields, createdAt: Date = .now) throws {
        self.localID = localID
        self.createdAt = createdAt
        dayKey = ""
        fieldsData = Data()
        syncStateRaw = SyncState.pendingCreate.rawValue
        try show(fields)
    }

    func show(_ fields: WorkoutFields) throws {
        dayKey = fields.doneOn.rawValue
        activityID = fields.activityID
        fieldsData = try JSONCoding.makeEncoder().encode(fields)
    }

    var server: WorkoutDTO? {
        serverData.flatMap { try? JSONCoding.makeDecoder().decode(WorkoutDTO.self, from: $0) }
    }

    func setServer(_ dto: WorkoutDTO) throws {
        remoteID = dto.id
        createdAt = dto.createdAt
        serverData = try JSONCoding.makeEncoder().encode(dto)
        refusal = nil
    }

    /// Keeps it with why. The server may have stored it all the same, when it was given up on after
    /// errors: what was sent is kept, to tell what's been changed here since. (The first time's:
    /// that's the one the server would have.)
    func refuse(_ message: String, sent: WorkoutFields) throws {
        refusal = message
        guard serverData == nil else { return }
        serverData = try JSONCoding.makeEncoder().encode(
            WorkoutDTO(id: localID, fields: sent, createdAt: createdAt, clientID: localID.uuidString)
        )
    }

    /// Of a refused one: how it differs from what was sent.
    var editSinceSent: WorkoutChange {
        server.map { WorkoutChange(from: $0.fields, to: fields) } ?? .everything(of: fields)
    }

    static var visible: Predicate<CachedWorkout> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }

    /// Latest day first, as the server lists them.
    public static var latestFirst: FetchDescriptor<CachedWorkout> {
        FetchDescriptor(
            predicate: visible, sortBy: [SortDescriptor(\.dayKey, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)]
        )
    }

    public static func of(activity: UUID) -> FetchDescriptor<CachedWorkout> {
        let deleted = SyncState.pendingDelete.rawValue
        let id: UUID? = activity
        return FetchDescriptor(predicate: #Predicate { $0.activityID == id && $0.syncStateRaw != deleted })
    }
}

public extension CachedProfile {
    /// ``timeZone``, nil also when it's empty: the account goes by the server's.
    var ownTimeZone: String? { timeZone.flatMap { $0.isEmpty ? nil : $0 } }
}
