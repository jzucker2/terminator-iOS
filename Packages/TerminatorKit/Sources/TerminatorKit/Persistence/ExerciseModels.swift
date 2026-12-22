import Foundation
import SwiftData

/// An exercise or a yoga pose: the library's, the user's version of one, or their own, with
/// changes not sent yet (SchemaV18). What the list searches and filters by has columns; the rest
/// is ``fields``.
@Model
public final class CachedExercise {
    /// This row's own id: one added offline has no server id yet. A pulled one's is its server id.
    @Attribute(.unique) public var localID: UUID
    public var remoteID: UUID?
    public var kind: String
    /// `library`, `customized` or `own`, as shown: a library one changed here is `customized`.
    public var source: String
    public var name: String
    /// The name, and all its names, as they're searched (``ExerciseFilter/plain(_:)``).
    public var sortName: String
    public var searchText: String
    public var category: String?
    public var level: String?
    public var equipment: String?
    /// All it works, each between spaces.
    public var musclesText: String
    public var attribution: String?
    /// The ``ExerciseFields`` shown, as JSON.
    public var fieldsData: Data
    /// The server's ``ExerciseDTO``, as JSON, while a change is queued: what shows again when
    /// it's refused. Nil otherwise: what's shown is the server's.
    public var serverData: Data?
    /// The library's own, as JSON, once the user has a version of it, if it was cached before:
    /// what "Undo my changes" shows at once.
    public var libraryData: Data?
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var fields: ExerciseFields {
        (try? JSONCoding.makeDecoder().decode(ExerciseFields.self, from: fieldsData)) ?? ExerciseFields(name: name)
    }

    public func works(_ muscle: String) -> Bool { musclesText.contains(" \(muscle) ") }

    init(localID: UUID, kind: String, fields: ExerciseFields) throws {
        self.localID = localID
        self.kind = kind
        source = ExerciseWords.own
        name = fields.name
        sortName = ""
        searchText = ""
        musclesText = ""
        fieldsData = Data()
        syncStateRaw = SyncState.pendingCreate.rawValue
        try show(fields)
    }

    convenience init(dto: ExerciseDTO) throws {
        try self.init(localID: dto.id, kind: dto.kind, fields: dto.fields)
        syncState = .synced
        try setServer(dto)
        try show(dto)
    }

    func show(_ fields: ExerciseFields) throws {
        name = fields.name
        sortName = ExerciseFilter.plain(fields.name)
        searchText = ([fields.name, fields.sanskrit ?? ""] + fields.altNames).map(ExerciseFilter.plain).joined(separator: " ")
        category = fields.category
        level = fields.level
        equipment = fields.equipment
        musclesText = " " + (fields.muscles + fields.secondaryMuscles).joined(separator: " ") + " "
        fieldsData = try JSONCoding.makeEncoder().encode(fields)
    }

    func show(_ dto: ExerciseDTO) throws {
        kind = dto.kind
        source = dto.source
        attribution = dto.attribution
        try show(dto.fields)
    }

    /// The user's change over what's shown: one of the library's is then their version.
    func show(_ change: ExerciseChange) throws {
        try show(change.applied(to: fields))
        if source == ExerciseWords.library { source = ExerciseWords.customized }
    }

    /// The server's, whatever is queued on top. Nil for one never sent.
    var server: ExerciseDTO? {
        if let serverData { return try? JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: serverData) }
        guard let remoteID else { return nil }
        return ExerciseDTO(id: remoteID, kind: kind, source: source, fields: fields, attribution: attribution)
    }

    /// The library's, without the user's changes, when it's known.
    var original: ExerciseDTO? {
        if let server, server.source == ExerciseWords.library { return server }
        return libraryData.flatMap { try? JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: $0) }
    }

    /// Keeps the server's answer (``SyncStore`` then shows it, with what's queued on top).
    /// `keepingOriginal`: the library is still the one the cached original came from.
    func setServer(_ dto: ExerciseDTO, keepingOriginal: Bool = true) throws {
        let came = keepingOriginal && dto.source == ExerciseWords.customized ? original : nil
        libraryData = try came.map { try JSONCoding.makeEncoder().encode($0) }
        remoteID = dto.id
        serverData = try JSONCoding.makeEncoder().encode(dto)
    }
}

/// Which server version's library is cached: a new one is read again (SchemaV18). No row: not
/// read yet.
@Model
public final class CachedExerciseLibrary {
    public var version: String

    init(version: String) {
        self.version = version
    }
}

public extension CachedExercise {
    static var visible: Predicate<CachedExercise> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }
}
