import Foundation

/// What a user can change of an exercise or a yoga pose, by the server's names
/// (`ExerciseUpdate`, its 0.91.0).
public enum ExerciseField: String, CodingKey, Codable, CaseIterable, Sendable {
    case name, sanskrit, category, level, equipment, mechanic, force, muscles, description, cues, modifications, breath, gaze
    case altNames = "alt_names"
    case secondaryMuscles = "secondary_muscles"
    case avoidIf = "avoid_if"
    case holdSeconds = "hold_s"
}

/// An exercise's or a pose's details. Categories, muscles and the like are the server's values
/// (`lower_back`), as text: one a newer server adds is still shown (``ExerciseWords``).
public struct ExerciseFields: Codable, Sendable, Equatable {
    public var name: String
    public var altNames: [String] = []
    public var sanskrit: String?
    public var category: String?
    public var level: String?
    public var equipment: String?
    public var mechanic: String?
    public var force: String?
    public var muscles: [String] = []
    public var secondaryMuscles: [String] = []
    public var description: String?
    public var cues: [String] = []
    public var modifications: [String] = []
    public var avoidIf: [String] = []
    public var breath: String?
    public var gaze: String?
    public var holdSeconds: Int?

    public init(name: String) {
        self.name = name
    }

    // Computed, as key paths can't be kept in a constant every thread reads.
    static var texts: [(ExerciseField, WritableKeyPath<ExerciseFields, String?>)] {
        [
            (.sanskrit, \.sanskrit), (.category, \.category), (.level, \.level), (.equipment, \.equipment), (.mechanic, \.mechanic),
            (.force, \.force), (.description, \.description), (.breath, \.breath), (.gaze, \.gaze)
        ]
    }

    static var lists: [(ExerciseField, WritableKeyPath<ExerciseFields, [String]>)] {
        [
            (.altNames, \.altNames), (.muscles, \.muscles), (.secondaryMuscles, \.secondaryMuscles), (.cues, \.cues),
            (.modifications, \.modifications), (.avoidIf, \.avoidIf)
        ]
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: ExerciseField.self)
        self.init(name: try container.decode(String.self, forKey: .name))
        for (field, path) in Self.texts { self[keyPath: path] = try container.decodeIfPresent(String.self, forKey: field) }
        for (field, path) in Self.lists { self[keyPath: path] = try container.decodeIfPresent([String].self, forKey: field) ?? [] }
        holdSeconds = try container.decodeIfPresent(Int.self, forKey: .holdSeconds)
    }

    public func encode(to encoder: any Encoder) throws {
        try encode(Set(ExerciseField.allCases), to: encoder)
    }

    /// Only `fields`, a cleared one as `null`: what a `PATCH` changes.
    func encode(_ fields: Set<ExerciseField>, to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: ExerciseField.self)
        if fields.contains(.name) { try container.encode(name, forKey: .name) }
        for (field, path) in Self.texts where fields.contains(field) { try container.encode(self[keyPath: path], forKey: field) }
        for (field, path) in Self.lists where fields.contains(field) { try container.encode(self[keyPath: path], forKey: field) }
        if fields.contains(.holdSeconds) { try container.encode(holdSeconds, forKey: .holdSeconds) }
    }

    /// These, with `fields` taken from `other`.
    func taking(_ fields: Set<ExerciseField>, from other: ExerciseFields) -> ExerciseFields {
        var result = self
        if fields.contains(.name) { result.name = other.name }
        for (field, path) in Self.texts where fields.contains(field) { result[keyPath: path] = other[keyPath: path] }
        for (field, path) in Self.lists where fields.contains(field) { result[keyPath: path] = other[keyPath: path] }
        if fields.contains(.holdSeconds) { result.holdSeconds = other.holdSeconds }
        return result
    }
}

/// A change to one: only what was edited is sent, so a change made on the web to anything else
/// stays. (``ExercisePatch`` is what goes to the server.)
public struct ExerciseChange: Codable, Sendable, Equatable {
    public var fields: ExerciseFields
    public var changed: Set<ExerciseField>

    /// What `new` changes of `old`.
    public init(from old: ExerciseFields, to new: ExerciseFields) {
        fields = new
        changed = Set(ExerciseField.allCases.filter { old.taking([$0], from: new) != old })
    }

    /// This one, then a newer one, as one.
    func merged(with newer: ExerciseChange) -> ExerciseChange {
        var both = self
        both.fields = fields.taking(newer.changed, from: newer.fields)
        both.changed.formUnion(newer.changed)
        return both
    }

    func applied(to old: ExerciseFields) -> ExerciseFields { old.taking(changed, from: fields) }
}

/// The body of a `PATCH`: the changed fields alone.
struct ExercisePatch: Encodable, Sendable {
    var change: ExerciseChange

    func encode(to encoder: any Encoder) throws {
        try change.fields.encode(change.changed, to: encoder)
    }
}

/// The body of a `POST`: everything, with its kind.
struct NewExercise: Encodable, Sendable {
    var kind: String
    var fields: ExerciseFields

    private enum CodingKeys: String, CodingKey { case kind }

    func encode(to encoder: any Encoder) throws {
        try fields.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
    }
}

/// An exercise or a yoga pose: the library's, the user's version of one, or one of their own.
public struct ExerciseDTO: Codable, Sendable, Equatable, Identifiable {
    /// The library's keep theirs when changed, and on every server.
    public var id: UUID
    /// `exercise` or `pose` (``ExerciseWords``).
    public var kind: String
    /// `library`, `customized` or `own`.
    public var source: String
    public var fields: ExerciseFields
    /// The credit its licence asks for, to show with it.
    public var attribution: String?
    public var clientID: String?

    private enum CodingKeys: String, CodingKey {
        case id, kind, source, attribution
        case clientID = "client_id"
    }

    public init(id: UUID, kind: String, source: String, fields: ExerciseFields, attribution: String? = nil, clientID: String? = nil) {
        self.id = id
        self.kind = kind
        self.source = source
        self.fields = fields
        self.attribution = attribution
        self.clientID = clientID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        source = try container.decode(String.self, forKey: .source)
        fields = try ExerciseFields(from: decoder)
        attribution = try container.decodeIfPresent(String.self, forKey: .attribution)
        clientID = try container.decodeIfPresent(String.self, forKey: .clientID)
    }

    public func encode(to encoder: any Encoder) throws {
        try fields.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(source, forKey: .source)
        try container.encode(attribution, forKey: .attribution)
        try container.encode(clientID, forKey: .clientID)
    }
}

/// `GET /exercises`: a page, and how many match in all.
public struct ExerciseListDTO: Codable, Sendable, Equatable {
    public var total: Int
    public var items: [ExerciseDTO]
    /// Sent back as `cursor` for the next page; nil on the last.
    public var nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case total, items
        case nextCursor = "next_cursor"
    }
}

public extension API {
    /// A page of the library with the user's own, or of one `source`: the server sends at most 500.
    static func exercises(source: String? = nil, limit: Int, cursor: String? = nil) -> Endpoint<ExerciseListDTO> {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let source { query.append(URLQueryItem(name: "source", value: source)) }
        return Endpoint(.get, "exercises", query: query)
    }

    static func exercise(_ id: UUID) -> Endpoint<ExerciseDTO> {
        Endpoint(.get, "exercises/\(id.uuidString.lowercased())")
    }

    /// With its local id as its `client_id`, so a retry gets the one stored the first time.
    static func addExercise(kind: String, _ fields: ExerciseFields, clientID: UUID) -> Endpoint<ExerciseDTO> {
        Endpoint(.post, "exercises", json: WithClientID(body: NewExercise(kind: kind, fields: fields), clientID: clientID))
    }

    static func updateExercise(_ id: UUID, _ change: ExerciseChange) -> Endpoint<ExerciseDTO> {
        Endpoint(.patch, "exercises/\(id.uuidString.lowercased())", json: ExercisePatch(change: change))
    }

    /// Deletes one of the user's own, or their changes to one of the library's.
    static func deleteExercise(_ id: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "exercises/\(id.uuidString.lowercased())")
    }
}
