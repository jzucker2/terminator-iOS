import Foundation

/// One set of an exercise: how many times, for how long, or both. No weight is body weight.
public struct WorkoutSet: Codable, Sendable, Equatable {
    public var reps: Int?
    public var weightKg: Double?
    public var durationSeconds: Int?

    public init(reps: Int? = nil, weightKg: Double? = nil, durationSeconds: Int? = nil) {
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case reps
        case weightKg = "weight_kg"
        case durationSeconds = "duration_s"
    }
}

/// An exercise or a pose done in a workout, with its sets, as the server sends it. Only the
/// exercise, the sets and the note are sent (``WorkoutEntrySent``): the rest is for showing it.
public struct WorkoutEntry: Codable, Sendable, Equatable, Identifiable {
    /// New on the server each time a workout's entries are sent.
    public var id: UUID
    /// The exercise's local id here until it's sent (``SyncStore/workoutToSend(_:)``).
    public var exerciseID: UUID
    public var name: String
    public var kind: String
    /// One of the user's own, deleted since: it keeps the name it had.
    public var exerciseDeleted: Bool
    /// The credit a pose's licence asks for, shown with it.
    public var attribution: String?
    public var sets: [WorkoutSet]
    public var note: String?

    public init(
        id: UUID = UUID(), exerciseID: UUID, name: String, kind: String, exerciseDeleted: Bool = false,
        attribution: String? = nil, sets: [WorkoutSet] = [], note: String? = nil
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.name = name
        self.kind = kind
        self.exerciseDeleted = exerciseDeleted
        self.attribution = attribution
        self.sets = sets
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, attribution, sets, note
        case exerciseID = "exercise_id"
        case exerciseDeleted = "exercise_deleted"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        exerciseID = try values.decode(UUID.self, forKey: .exerciseID)
        name = try values.decode(String.self, forKey: .name)
        kind = try values.decode(String.self, forKey: .kind)
        exerciseDeleted = try values.decodeIfPresent(Bool.self, forKey: .exerciseDeleted) ?? false
        attribution = try values.decodeIfPresent(String.self, forKey: .attribution)
        sets = try values.decodeIfPresent([WorkoutSet].self, forKey: .sets) ?? []
        note = try values.decodeIfPresent(String.self, forKey: .note)
    }
}

/// What's sent of an entry.
struct WorkoutEntrySent: Encodable, Sendable, Equatable {
    var exerciseID: UUID
    var sets: [WorkoutSet]
    var note: String?

    init(_ entry: WorkoutEntry) {
        exerciseID = entry.exerciseID
        sets = entry.sets
        note = entry.note
    }

    private enum CodingKeys: String, CodingKey {
        case sets, note
        case exerciseID = "exercise_id"
    }
}

/// What the user typed of a workout.
public struct WorkoutFields: Codable, Sendable, Equatable {
    public var name: String?
    public var doneOn: DayKey
    public var note: String?
    /// The activity it was, if any: one has at most one workout.
    public var activityID: UUID?
    public var entries: [WorkoutEntry]
    /// The local id of the routine it's logged from: never sent, and kept until the server has it
    /// as it was saved here. (What the server answers has none.)
    var startedFrom: UUID?

    public init(name: String? = nil, doneOn: DayKey, note: String? = nil, activityID: UUID? = nil, entries: [WorkoutEntry] = []) {
        self.name = name
        self.doneOn = doneOn
        self.note = note
        self.activityID = activityID
        self.entries = entries
    }

    /// Its name, or what was done when it has none.
    public var title: String {
        if let name { return name }
        return entries.isEmpty ? "Workout" : entries.map(\.name).joined(separator: ", ")
    }

    /// "3 exercises, 8 sets"; nil for none.
    public var summary: String? { Self.summary(of: entries) }

    static func summary(of entries: [WorkoutEntry]) -> String? {
        guard !entries.isEmpty else { return nil }
        let sets = entries.reduce(0) { $0 + $1.sets.count }
        let done = entries.count == 1 ? "1 exercise" : "\(entries.count) exercises"
        return sets == 0 ? done : done + (sets == 1 ? ", 1 set" : ", \(sets) sets")
    }

    func taking(_ fields: Set<WorkoutField>, from other: WorkoutFields) -> WorkoutFields {
        var result = self
        if fields.contains(.name) { result.name = other.name }
        if fields.contains(.doneOn) { result.doneOn = other.doneOn }
        if fields.contains(.note) { result.note = other.note }
        if fields.contains(.activityID) { result.activityID = other.activityID }
        if fields.contains(.entries) { result.entries = other.entries }
        return result
    }
}

public enum WorkoutField: String, CodingKey, Codable, CaseIterable, Sendable {
    case name, note, entries
    case doneOn = "done_on"
    case activityID = "activity_id"
}

/// The fields of a workout that were edited. Its entries go whole: the server replaces them all.
public struct WorkoutChange: Codable, Sendable, Equatable {
    public var fields: WorkoutFields
    public var changed: Set<WorkoutField>

    public init(from old: WorkoutFields, to new: WorkoutFields) {
        fields = new
        changed = []
        if old.name != new.name { changed.insert(.name) }
        if old.doneOn != new.doneOn { changed.insert(.doneOn) }
        if old.note != new.note { changed.insert(.note) }
        if old.activityID != new.activityID { changed.insert(.activityID) }
        // By what's sent of them: an exercise renamed since isn't an edit.
        if old.entries.map(WorkoutEntrySent.init) != new.entries.map(WorkoutEntrySent.init) { changed.insert(.entries) }
    }

    init(_ fields: WorkoutFields, changed: Set<WorkoutField>) {
        self.fields = fields
        self.changed = changed
    }

    static func everything(of fields: WorkoutFields) -> WorkoutChange {
        WorkoutChange(fields, changed: Set(WorkoutField.allCases))
    }

    /// This one, then a newer one, as one.
    func merged(with newer: WorkoutChange) -> WorkoutChange {
        var both = self
        both.fields = fields.taking(newer.changed, from: newer.fields)
        both.changed.formUnion(newer.changed)
        return both
    }

    func applied(to old: WorkoutFields) -> WorkoutFields { old.taking(changed, from: fields) }
}

/// `PATCH /workouts/{id}`: only what was edited, `null` for what was cleared.
struct WorkoutPatch: Encodable, Sendable {
    var change: WorkoutChange

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: WorkoutField.self)
        for field in change.changed {
            switch field {
            case .name: try values.encode(change.fields.name, forKey: field)
            case .doneOn: try values.encode(change.fields.doneOn, forKey: field)
            case .note: try values.encode(change.fields.note, forKey: field)
            case .activityID: try values.encode(change.fields.activityID, forKey: field)
            case .entries: try values.encode(change.fields.entries.map(WorkoutEntrySent.init), forKey: field)
            }
        }
    }
}

struct NewWorkout: Encodable, Sendable {
    var fields: WorkoutFields
    /// Copies this routine's exercises instead of `entries`: the server refuses both.
    var routineID: UUID?

    private enum RoutineKey: String, CodingKey { case routineID = "routine_id" }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: WorkoutField.self)
        try values.encodeIfPresent(fields.name, forKey: .name)
        try values.encode(fields.doneOn, forKey: .doneOn)
        try values.encodeIfPresent(fields.note, forKey: .note)
        try values.encodeIfPresent(fields.activityID, forKey: .activityID)
        if let routineID {
            var routine = encoder.container(keyedBy: RoutineKey.self)
            try routine.encode(routineID, forKey: .routineID)
        } else {
            try values.encode(fields.entries.map(WorkoutEntrySent.init), forKey: .entries)
        }
    }
}

/// A workout as `GET /workouts` answers it (the server's `WorkoutPublic`, its 0.92.0).
public struct WorkoutDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var fields: WorkoutFields
    /// Orders those of a day.
    public var createdAt: Date
    public var clientID: String?

    public init(id: UUID, fields: WorkoutFields, createdAt: Date, clientID: String? = nil) {
        self.id = id
        self.fields = fields
        self.createdAt = createdAt
        self.clientID = clientID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case clientID = "client_id"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        clientID = try values.decodeIfPresent(String.self, forKey: .clientID)
        let typed = try decoder.container(keyedBy: WorkoutField.self)
        fields = WorkoutFields(
            name: try typed.decodeIfPresent(String.self, forKey: .name),
            doneOn: try typed.decode(DayKey.self, forKey: .doneOn),
            note: try typed.decodeIfPresent(String.self, forKey: .note),
            activityID: try typed.decodeIfPresent(UUID.self, forKey: .activityID),
            entries: try typed.decode([WorkoutEntry].self, forKey: .entries)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(createdAt, forKey: .createdAt)
        try values.encodeIfPresent(clientID, forKey: .clientID)
        var typed = encoder.container(keyedBy: WorkoutField.self)
        try typed.encode(fields.name, forKey: .name)
        try typed.encode(fields.doneOn, forKey: .doneOn)
        try typed.encode(fields.note, forKey: .note)
        try typed.encode(fields.activityID, forKey: .activityID)
        try typed.encode(fields.entries, forKey: .entries)
    }
}

public struct WorkoutListDTO: Codable, Sendable {
    /// How many match, on every page.
    public var total: Int
    public var items: [WorkoutDTO]
    /// Sent back as `cursor`, with the same filters, for the next page; nil on the last.
    public var nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case total, items
        case nextCursor = "next_cursor"
    }
}

extension API {
    /// Latest day first, at most 100. `last`: done on that day or before.
    static func workouts(
        last: DayKey? = nil, activityID: UUID? = nil, limit: Int, cursor: String? = nil
    ) -> Endpoint<WorkoutListDTO> {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let last { query.append(URLQueryItem(name: "last", value: last.rawValue)) }
        if let activityID { query.append(URLQueryItem(name: "activity_id", value: activityID.uuidString.lowercased())) }
        return Endpoint(.get, "workouts", query: query)
    }

    static func workout(_ id: UUID) -> Endpoint<WorkoutDTO> {
        Endpoint(.get, "workouts/\(id.uuidString.lowercased())")
    }

    /// With its local id as its `client_id`, so a retry gets the one stored the first time.
    static func addWorkout(_ fields: WorkoutFields, routineID: UUID? = nil, clientID: UUID) -> Endpoint<WorkoutDTO> {
        Endpoint(.post, "workouts", json: WithClientID(body: NewWorkout(fields: fields, routineID: routineID), clientID: clientID))
    }

    static func updateWorkout(_ id: UUID, _ change: WorkoutChange) -> Endpoint<WorkoutDTO> {
        Endpoint(.patch, "workouts/\(id.uuidString.lowercased())", json: WorkoutPatch(change: change))
    }

    static func deleteWorkout(_ id: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "workouts/\(id.uuidString.lowercased())")
    }
}
