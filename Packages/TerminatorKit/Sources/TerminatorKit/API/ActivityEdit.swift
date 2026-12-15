import Foundation

/// `PATCH /activities/{id}`: changes made on Strava. Fields left `nil` aren't sent (the server
/// keeps them). Also what an ``OutboxOperation/editActivity(activityID:edit:)`` queues.
public struct ActivityEdit: Codable, Sendable, Equatable {
    /// One of Strava's sport types (``SportType``).
    public var sportType: String?
    /// One of the user's gear ids (`g…` shoes, `b…` bikes).
    public var gearID: String?
    /// Takes the gear off. The server refuses it (403) unless removing gear is allowed in its
    /// Settings, and refuses `gear_id: null`, so nothing removes gear by accident.
    public var removeGear = false
    /// `""` empties it.
    public var description: String?
    public var commute: Bool?
    public var trainer: Bool?

    public init(
        sportType: String? = nil, gearID: String? = nil, removeGear: Bool = false, description: String? = nil,
        commute: Bool? = nil, trainer: Bool? = nil
    ) {
        self.sportType = sportType
        self.gearID = gearID
        self.removeGear = removeGear
        self.description = description
        self.commute = commute
        self.trainer = trainer
    }

    /// Changes nothing: the server would refuse it (422).
    public var isEmpty: Bool {
        sportType == nil && gearID == nil && !removeGear && description == nil && commute == nil && trainer == nil
    }

    /// This edit with a later one on top: what the later one sets wins, and the rest is kept,
    /// so two edits made offline send both changes. New gear and removing gear replace each other.
    public func merged(with newer: ActivityEdit) -> ActivityEdit {
        var merged = self
        if let sport = newer.sportType { merged.sportType = sport }
        if let gear = newer.gearID {
            merged.gearID = gear
            merged.removeGear = false
        }
        if newer.removeGear {
            merged.gearID = nil
            merged.removeGear = true
        }
        if let text = newer.description { merged.description = text }
        if let commute = newer.commute { merged.commute = commute }
        if let trainer = newer.trainer { merged.trainer = trainer }
        return merged
    }

    private enum CodingKeys: String, CodingKey {
        case description, commute, trainer
        case sportType = "sport_type"
        case gearID = "gear_id"
        case removeGear = "remove_gear"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sportType = try container.decodeIfPresent(String.self, forKey: .sportType)
        gearID = try container.decodeIfPresent(String.self, forKey: .gearID)
        removeGear = try container.decodeIfPresent(Bool.self, forKey: .removeGear) ?? false
        description = try container.decodeIfPresent(String.self, forKey: .description)
        commute = try container.decodeIfPresent(Bool.self, forKey: .commute)
        trainer = try container.decodeIfPresent(Bool.self, forKey: .trainer)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(sportType, forKey: .sportType)
        try container.encodeIfPresent(gearID, forKey: .gearID)
        if removeGear {
            try container.encode(true, forKey: .removeGear)
        }
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(commute, forKey: .commute)
        try container.encodeIfPresent(trainer, forKey: .trainer)
    }
}
