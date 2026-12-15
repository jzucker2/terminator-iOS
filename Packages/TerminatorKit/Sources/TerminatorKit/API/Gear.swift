import Foundation

/// A bike or pair of shoes (`GET /gear`), with what the server worked out from the activities
/// that use it. The `is_…` and `local_default` fields are the user's own, kept on the server only
/// (Strava's API can't change them on Strava); `active`, `running` and `default` are what they
/// come to.
public struct GearDTO: Codable, Sendable, Equatable, Identifiable {
    /// Strava's id: `g…` for shoes, `b…` for bikes.
    public var id: String
    /// `shoe`, `bike` or `other`.
    public var kind: String
    public var name: String?
    public var brandName: String?
    public var modelName: String?
    public var description: String?
    /// Strava's default of its kind.
    public var primary: Bool?
    /// Strava's "retired", when it sends one.
    public var retired: Bool?
    /// Strava's total, including distance added by hand on Strava.
    public var distanceMeters: Double?
    /// Strava says it's gone (deleted there); its last details stay.
    public var deletedInStrava: Bool
    /// The user's "in use": nil follows Strava (in use unless retired).
    public var isActive: Bool?
    /// The user's "for runs": nil follows the kind (shoes are).
    public var isRunning: Bool?
    /// The user's default of its kind, here only; replaces any other of its kind.
    public var localDefault: Bool
    public var activityCount: Int
    /// The synced activities' distance with it (not Strava's total).
    public var activityDistanceMeters: Double
    public var firstUsedAt: Date?
    public var lastUsedAt: Date?
    public var active: Bool
    public var running: Bool
    /// The default of its kind: the user's if they set one, otherwise Strava's.
    public var isDefault: Bool

    public init(
        id: String, kind: String, name: String?, brandName: String? = nil, modelName: String? = nil,
        active: Bool = true, isDefault: Bool = false, distanceMeters: Double? = nil, activityCount: Int = 0,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.brandName = brandName
        self.modelName = modelName
        self.active = active
        self.isDefault = isDefault
        primary = isDefault
        retired = !active
        running = kind == "shoe"
        deletedInStrava = false
        localDefault = false
        self.distanceMeters = distanceMeters
        self.activityCount = activityCount
        activityDistanceMeters = distanceMeters ?? 0
        self.lastUsedAt = lastUsedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        brandName = try container.decodeIfPresent(String.self, forKey: .brandName)
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        primary = try container.decodeIfPresent(Bool.self, forKey: .primary)
        retired = try container.decodeIfPresent(Bool.self, forKey: .retired)
        distanceMeters = try container.decodeIfPresent(Double.self, forKey: .distanceMeters)
        deletedInStrava = try container.decodeIfPresent(Bool.self, forKey: .deletedInStrava) ?? false
        isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
        isRunning = try container.decodeIfPresent(Bool.self, forKey: .isRunning)
        localDefault = try container.decodeIfPresent(Bool.self, forKey: .localDefault) ?? false
        activityCount = try container.decodeIfPresent(Int.self, forKey: .activityCount) ?? 0
        activityDistanceMeters = try container.decodeIfPresent(Double.self, forKey: .activityDistanceMeters) ?? 0
        firstUsedAt = try container.decodeIfPresent(Date.self, forKey: .firstUsedAt)
        lastUsedAt = try container.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? true
        running = try container.decodeIfPresent(Bool.self, forKey: .running) ?? (kind == "shoe")
        isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    }

    /// Its name, or its brand and model when it has none.
    public var displayName: String {
        GearDTO.displayName(id: id, name: name, brandName: brandName, modelName: modelName)
    }

    static func displayName(id: String, name: String?, brandName: String?, modelName: String?) -> String {
        if let name, !name.isEmpty { return name }
        let made = [brandName, modelName].compactMap(\.self).joined(separator: " ")
        return made.isEmpty ? id : made
    }

    private enum CodingKeys: String, CodingKey {
        case kind, name, active, description, primary, retired, running
        case id = "strava_id"
        case brandName = "brand_name"
        case modelName = "model_name"
        case distanceMeters = "distance_m"
        case deletedInStrava = "deleted_in_strava"
        case isActive = "is_active"
        case isRunning = "is_running"
        case localDefault = "local_default"
        case activityCount = "activity_count"
        case activityDistanceMeters = "activity_distance_m"
        case firstUsedAt = "first_used_at"
        case lastUsedAt = "last_used_at"
        case isDefault = "default"
    }
}

/// One of the user's own settings for an item of gear, as queued (one per setting, so a later
/// change to the same one replaces it) and sent (`PATCH /gear/{id}`).
public enum GearChange: Codable, Sendable, Equatable {
    /// In use or retired; nil follows Strava again.
    case active(Bool?)
    /// Offered for runs; nil follows the kind again.
    case running(Bool?)
    /// The default of its kind here (replacing any other), or not.
    case localDefault(Bool)

    var field: String {
        switch self {
        case .active: "active"
        case .running: "running"
        case .localDefault: "default"
        }
    }
}

/// `PATCH /gear/{id}`'s body: the one field changed, with an explicit null where it's one
/// (null follows Strava again, while a field left out stays as it is).
struct GearUpdateBody: Encodable {
    var change: GearChange

    private enum CodingKeys: String, CodingKey {
        case isActive = "is_active"
        case isRunning = "is_running"
        case localDefault = "local_default"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch change {
        case let .active(value): try container.encode(value, forKey: .isActive)
        case let .running(value): try container.encode(value, forKey: .isRunning)
        case let .localDefault(value): try container.encode(value, forKey: .localDefault)
        }
    }
}

/// `POST /gear/{id}/refresh`: a job is queued to fetch it from Strava again.
public struct GearRefresh: Codable, Sendable, Equatable {
    public var queued: Int

    private enum CodingKeys: String, CodingKey {
        case queued
    }
}
