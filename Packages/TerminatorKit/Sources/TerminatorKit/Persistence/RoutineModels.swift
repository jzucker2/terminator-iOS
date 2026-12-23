import Foundation
import SwiftData

/// A routine, built in or the user's own, with changes not sent yet (SchemaV20).
@Model
public final class CachedRoutine {
    /// This row's own id, and its `client_id` for one made here. A pulled one's is its server id.
    @Attribute(.unique) public var localID: UUID
    public var remoteID: UUID?
    /// ``RoutineDTO/library`` or ``RoutineDTO/own``.
    public var source: String
    /// Its place in the server's list, which keeps the built-in ones in order.
    public var position: Int
    /// The ``RoutineFields`` shown, as JSON.
    public var fieldsData: Data
    /// The server's ``RoutineDTO``, as JSON: what shows again when a change is refused. Nil for
    /// one never stored.
    public var serverData: Data?
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var fields: RoutineFields {
        (try? JSONCoding.makeDecoder().decode(RoutineFields.self, from: fieldsData)) ?? RoutineFields(name: "Routine")
    }

    public var isBuiltIn: Bool { source == RoutineDTO.library }

    /// What a workout in the rotation is tied to it by: the server's id once there is one.
    public var linkID: UUID { remoteID ?? localID }

    /// `id`: either of its ids, since one tied before it was sent is by the local one.
    public func isKnown(as id: UUID) -> Bool { remoteID == id || localID == id }

    init(localID: UUID, fields: RoutineFields, source: String = RoutineDTO.own) throws {
        self.localID = localID
        self.source = source
        position = 0
        fieldsData = Data()
        syncStateRaw = SyncState.pendingCreate.rawValue
        try show(fields)
    }

    func show(_ fields: RoutineFields) throws { fieldsData = try JSONCoding.makeEncoder().encode(fields) }

    var server: RoutineDTO? {
        serverData.flatMap { try? JSONCoding.makeDecoder().decode(RoutineDTO.self, from: $0) }
    }

    func setServer(_ dto: RoutineDTO) throws {
        remoteID = dto.id
        source = dto.source
        serverData = try JSONCoding.makeEncoder().encode(dto)
    }

    public static var visible: Predicate<CachedRoutine> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }

    /// The user's own by name, then the built-in ones, as the server lists them.
    public static func inOrder(_ routines: [CachedRoutine]) -> [CachedRoutine] {
        let own = routines.filter { !$0.isBuiltIn }.map { ($0, $0.fields.name) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0)
        return own + routines.filter(\.isBuiltIn).sorted { $0.position < $1.position }
    }
}
