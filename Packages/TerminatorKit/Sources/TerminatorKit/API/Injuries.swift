import Foundation

/// Which side of the body, for a part that has two.
public enum InjurySide: String, Codable, Sendable, CaseIterable {
    case left, right, both
}

/// How an injury feels at a check-in, against the last one.
public enum CheckInFeeling: String, Codable, Sendable, CaseIterable {
    case better, same, worse
}

/// A check-in on an injury: how it was on a day.
public struct CheckInDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var checkedOn: DayKey
    /// 0 (none) to 10 (the worst).
    public var pain: Int?
    public var feeling: CheckInFeeling?
    public var note: String?
    public var createdAt: Date

    /// What the user said, to compare with a check-in queued here.
    public var fields: CheckInFields { CheckInFields(checkedOn: checkedOn, pain: pain, feeling: feeling, note: note) }

    public init(id: UUID, checkedOn: DayKey, pain: Int?, feeling: CheckInFeeling?, note: String?, createdAt: Date) {
        self.id = id
        self.checkedOn = checkedOn
        self.pain = pain
        self.feeling = feeling
        self.note = note
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, pain, feeling, note
        case checkedOn = "checked_on"
        case createdAt = "created_at"
    }
}

/// An injury (`GET /injuries`, with its latest check-in; `GET /injuries/{id}`, with them all).
/// Health information: never logged, and kept out of bug reports.
public struct InjuryDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var bodyPart: String?
    public var side: InjurySide?
    public var startedOn: DayKey
    /// nil while it lasts.
    public var endedOn: DayKey?
    public var note: String?
    public var createdAt: Date
    public var lastCheckIn: CheckInDTO?
    /// Newest first; only in one injury's answer.
    public var checkIns: [CheckInDTO]?

    public init(
        id: UUID, fields: InjuryFields, createdAt: Date, lastCheckIn: CheckInDTO? = nil, checkIns: [CheckInDTO]? = nil
    ) {
        self.id = id
        name = fields.name
        bodyPart = fields.bodyPart
        side = fields.side
        startedOn = fields.startedOn
        endedOn = fields.endedOn
        note = fields.note
        self.createdAt = createdAt
        self.lastCheckIn = lastCheckIn
        self.checkIns = checkIns
    }

    public var fields: InjuryFields {
        get { InjuryFields(name: name, bodyPart: bodyPart, side: side, startedOn: startedOn, endedOn: endedOn, note: note) }
        set {
            name = newValue.name
            bodyPart = newValue.bodyPart
            side = newValue.side
            startedOn = newValue.startedOn
            endedOn = newValue.endedOn
            note = newValue.note
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, side, note
        case bodyPart = "body_part"
        case startedOn = "started_on"
        case endedOn = "ended_on"
        case createdAt = "created_at"
        case lastCheckIn = "last_check_in"
        case checkIns = "check_ins"
    }
}

/// What the user says about an injury: sent whole to add one (`POST /injuries`) or change one
/// (`PATCH /injuries/{id}`), with explicit nulls, since a null clears a field there (`ended_on:
/// null` makes it current again). Check it with ``InjuryRules`` first.
public struct InjuryFields: Codable, Sendable, Equatable {
    public var name: String
    public var bodyPart: String?
    public var side: InjurySide?
    public var startedOn: DayKey
    public var endedOn: DayKey?
    public var note: String?

    public init(
        name: String, bodyPart: String? = nil, side: InjurySide? = nil, startedOn: DayKey, endedOn: DayKey? = nil,
        note: String? = nil
    ) {
        self.name = name
        self.bodyPart = bodyPart
        self.side = side
        self.startedOn = startedOn
        self.endedOn = endedOn
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case name, side, note
        case bodyPart = "body_part"
        case startedOn = "started_on"
        case endedOn = "ended_on"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(bodyPart, forKey: .bodyPart)
        try container.encode(side, forKey: .side)
        try container.encode(startedOn, forKey: .startedOn)
        try container.encode(endedOn, forKey: .endedOn)
        try container.encode(note, forKey: .note)
    }
}

/// A check-in to add (`POST /injuries/{id}/check-ins`): at least one of pain, feeling and note.
public struct CheckInFields: Codable, Sendable, Equatable {
    public var checkedOn: DayKey
    public var pain: Int?
    public var feeling: CheckInFeeling?
    public var note: String?

    public init(checkedOn: DayKey, pain: Int? = nil, feeling: CheckInFeeling? = nil, note: String? = nil) {
        self.checkedOn = checkedOn
        self.pain = pain
        self.feeling = feeling
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case pain, feeling, note
        case checkedOn = "checked_on"
    }
}

public extension API {
    static func injuries() -> Endpoint<[InjuryDTO]> {
        Endpoint(.get, "injuries")
    }

    static func injury(_ id: UUID) -> Endpoint<InjuryDTO> {
        Endpoint(.get, "injuries/\(id.uuidString.lowercased())")
    }

    static func addInjury(_ fields: InjuryFields) -> Endpoint<InjuryDTO> {
        Endpoint(.post, "injuries", json: fields)
    }

    static func updateInjury(_ id: UUID, _ fields: InjuryFields) -> Endpoint<InjuryDTO> {
        Endpoint(.patch, "injuries/\(id.uuidString.lowercased())", json: fields)
    }

    static func deleteInjury(_ id: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "injuries/\(id.uuidString.lowercased())")
    }

    static func addCheckIn(_ injuryID: UUID, _ fields: CheckInFields) -> Endpoint<CheckInDTO> {
        Endpoint(.post, "injuries/\(injuryID.uuidString.lowercased())/check-ins", json: fields)
    }

    static func deleteCheckIn(_ injuryID: UUID, _ checkInID: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "injuries/\(injuryID.uuidString.lowercased())/check-ins/\(checkInID.uuidString.lowercased())")
    }

    static func updateGear(_ id: String, _ change: GearChange) -> Endpoint<GearDTO> {
        Endpoint(.patch, "gear/\(id)", json: GearUpdateBody(change: change))
    }

    static func refreshGear(_ id: String) -> Endpoint<GearRefresh> {
        Endpoint(.post, "gear/\(id)/refresh")
    }
}
