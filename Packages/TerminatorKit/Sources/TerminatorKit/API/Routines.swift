import Foundation

/// What the user typed of a routine: exercises in order, each with the sets to aim for. Its
/// entries are a workout's, so one becomes the other as it is.
public struct RoutineFields: Codable, Sendable, Equatable {
    public var name: String
    public var note: String?
    public var entries: [WorkoutEntry]

    public init(name: String, note: String? = nil, entries: [WorkoutEntry] = []) {
        self.name = name
        self.note = note
        self.entries = entries
    }

    /// "3 exercises, 8 sets"; nil for none.
    public var summary: String? { WorkoutFields.summary(of: entries) }

    func taking(_ fields: Set<RoutineField>, from other: RoutineFields) -> RoutineFields {
        RoutineFields(
            name: fields.contains(.name) ? other.name : name, note: fields.contains(.note) ? other.note : note,
            entries: fields.contains(.entries) ? other.entries : entries
        )
    }
}

public enum RoutineField: String, CodingKey, Codable, CaseIterable, Sendable {
    case name, note, entries
}

/// The fields of a routine that were edited. Its entries go whole: the server replaces them all.
public struct RoutineChange: Codable, Sendable, Equatable {
    public var fields: RoutineFields
    public var changed: Set<RoutineField>

    init(_ fields: RoutineFields, changed: Set<RoutineField>) {
        self.fields = fields
        self.changed = changed
    }

    public init(from old: RoutineFields, to new: RoutineFields) {
        fields = new
        changed = []
        if old.name != new.name { changed.insert(.name) }
        if old.note != new.note { changed.insert(.note) }
        if old.entries.map(WorkoutEntrySent.init) != new.entries.map(WorkoutEntrySent.init) { changed.insert(.entries) }
    }

    /// This one, then a newer one, as one.
    func merged(with newer: RoutineChange) -> RoutineChange {
        RoutineChange(fields.taking(newer.changed, from: newer.fields), changed: changed.union(newer.changed))
    }

    func applied(to old: RoutineFields) -> RoutineFields { old.taking(changed, from: fields) }
}

/// `PATCH /routines/{id}`: only what was edited, `null` for a cleared note.
struct RoutinePatch: Encodable, Sendable {
    var change: RoutineChange

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: RoutineField.self)
        for field in change.changed {
            switch field {
            case .name: try values.encode(change.fields.name, forKey: field)
            case .note: try values.encode(change.fields.note, forKey: field)
            case .entries: try values.encode(change.fields.entries.map(WorkoutEntrySent.init), forKey: field)
            }
        }
    }
}

struct NewRoutine: Encodable, Sendable {
    var fields: RoutineFields
    /// Copies this workout's exercises instead of `entries`: the server refuses both.
    var workoutID: UUID?

    private enum CodingKeys: String, CodingKey {
        case name, note, entries
        case workoutID = "workout_id"
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(fields.name, forKey: .name)
        try values.encodeIfPresent(fields.note, forKey: .note)
        if let workoutID {
            try values.encode(workoutID, forKey: .workoutID)
        } else {
            try values.encode(fields.entries.map(WorkoutEntrySent.init), forKey: .entries)
        }
    }
}

/// A routine as `GET /routines` answers it (the server's `RoutinePublic`, its 0.94.0).
public struct RoutineDTO: Codable, Sendable, Equatable, Identifiable {
    /// Built in: the same for everyone, and can't be changed.
    public static let library = "library"
    public static let own = "own"

    public var id: UUID
    public var fields: RoutineFields
    public var source: String
    public var clientID: String?

    public init(id: UUID, fields: RoutineFields, source: String = RoutineDTO.own, clientID: String? = nil) {
        self.id = id
        self.fields = fields
        self.source = source
        self.clientID = clientID
    }

    private enum CodingKeys: String, CodingKey {
        case id, source
        case clientID = "client_id"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        source = try values.decode(String.self, forKey: .source)
        clientID = try values.decodeIfPresent(String.self, forKey: .clientID)
        fields = try RoutineFields(from: decoder)  // its own keys
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(source, forKey: .source)
        try values.encodeIfPresent(clientID, forKey: .clientID)
        try fields.encode(to: encoder)
    }
}

public struct RoutineListDTO: Codable, Sendable {
    public var items: [RoutineDTO]
}

extension API {
    /// All of them: the user's own by name, then the built-in ones.
    static func routines() -> Endpoint<RoutineListDTO> { Endpoint(.get, "routines") }

    /// With its local id as its `client_id`, so a retry gets the one stored the first time.
    static func addRoutine(_ fields: RoutineFields, workoutID: UUID? = nil, clientID: UUID) -> Endpoint<RoutineDTO> {
        Endpoint(.post, "routines", json: WithClientID(body: NewRoutine(fields: fields, workoutID: workoutID), clientID: clientID))
    }

    static func updateRoutine(_ id: UUID, _ change: RoutineChange) -> Endpoint<RoutineDTO> {
        Endpoint(.patch, "routines/\(id.uuidString.lowercased())", json: RoutinePatch(change: change))
    }

    static func deleteRoutine(_ id: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "routines/\(id.uuidString.lowercased())")
    }
}
