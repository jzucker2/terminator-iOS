import Foundation

// Wire types for the terminator API (`/api/v1`). Each mirrors a model in the backend's
// `app/models`; only the fields the app uses are decoded, and unknown keys are ignored, so the
// server can add fields without breaking the app.

// MARK: - Auth and devices

public struct TokenPair: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
    }
}

public struct DeviceTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var deviceID: UUID

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case deviceID = "device_id"
    }
}

/// What the app says about itself when it logs in (`DeviceInfo` on the server).
public struct DeviceInfo: Codable, Sendable, Equatable {
    public var name: String
    public var platform: String
    public var appVersion: String?
    public var pushToken: String?
    public var pushSandbox: Bool
    /// The newest notification payload version this app reads, so the server holds a newer one
    /// back from this phone rather than sending what it would ignore (its 0.46.0; an older
    /// server ignores it).
    public var pushPayloadVersion: Int?

    public init(
        name: String, appVersion: String?, pushToken: String? = nil, pushSandbox: Bool, platform: String = "ios",
        pushPayloadVersion: Int? = PushPayload.supportedVersion
    ) {
        self.name = name
        self.platform = platform
        self.appVersion = appVersion
        self.pushToken = pushToken
        self.pushSandbox = pushSandbox
        self.pushPayloadVersion = pushPayloadVersion
    }

    private enum CodingKeys: String, CodingKey {
        case name, platform
        case appVersion = "app_version"
        case pushToken = "push_token"
        case pushSandbox = "push_sandbox"
        case pushPayloadVersion = "push_payload_version"
    }
}

struct DeviceLoginRequest: Encodable, Sendable {
    var email: String
    var password: String
    var device: DeviceInfo
}

/// `POST /auth/device-pair`: a QR code's pairing code, with this phone.
struct DevicePairRequest: Codable, Sendable {
    var code: String
    var device: DeviceInfo
}

struct RefreshRequest: Encodable, Sendable {
    var refreshToken: String

    private enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

/// `PATCH /devices/current`. Fields left `nil` aren't sent (the server keeps them);
/// `clearPushToken` sends `push_token: null`, which stops notifications to this device.
public struct DeviceUpdate: Encodable, Sendable, Equatable {
    public var name: String?
    public var appVersion: String?
    public var pushToken: String?
    public var pushSandbox: Bool?
    /// The notification payload version this app reads (``DeviceInfo/pushPayloadVersion``), sent
    /// again after an update.
    public var pushPayloadVersion: Int?
    public var clearPushToken = false

    public init(
        name: String? = nil, appVersion: String? = nil, pushToken: String? = nil,
        pushSandbox: Bool? = nil, pushPayloadVersion: Int? = nil, clearPushToken: Bool = false
    ) {
        self.name = name
        self.appVersion = appVersion
        self.pushToken = pushToken
        self.pushSandbox = pushSandbox
        self.pushPayloadVersion = pushPayloadVersion
        self.clearPushToken = clearPushToken
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case appVersion = "app_version"
        case pushToken = "push_token"
        case pushSandbox = "push_sandbox"
        case pushPayloadVersion = "push_payload_version"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(appVersion, forKey: .appVersion)
        if clearPushToken {
            try container.encodeNil(forKey: .pushToken)
        } else {
            try container.encodeIfPresent(pushToken, forKey: .pushToken)
        }
        try container.encodeIfPresent(pushSandbox, forKey: .pushSandbox)
        try container.encodeIfPresent(pushPayloadVersion, forKey: .pushPayloadVersion)
    }
}

public struct DeviceDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var platform: String
    public var appVersion: String?
    public var hasPushToken: Bool
    public var pushSandbox: Bool
    public var createdAt: Date
    public var lastSeenAt: Date
    public var current: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, platform, current
        case appVersion = "app_version"
        case hasPushToken = "has_push_token"
        case pushSandbox = "push_sandbox"
        case createdAt = "created_at"
        case lastSeenAt = "last_seen_at"
    }
}

/// `GET /version`: the version the server was built from.
public struct ServerVersion: Codable, Sendable, Equatable {
    public var version: String

    public init(version: String) {
        self.version = version
    }

    private enum CodingKeys: String, CodingKey {
        case version
    }
}

public struct JobAccepted: Codable, Sendable, Equatable {
    public var jobID: String
    public var status: String
    public var alreadyQueued: Bool

    private enum CodingKeys: String, CodingKey {
        case status
        case jobID = "job_id"
        case alreadyQueued = "already_queued"
    }
}

// MARK: - Users

public struct UserDTO: Codable, Sendable, Equatable {
    public var id: UUID
    public var email: String
    public var fullName: String?
    public var units: String
    public var weekStart: String
    public var timeFormat: String
    public var notifyNewActivities: Bool
    public var notifyAlways: Bool
    public var dailyStepGoal: Int?

    private enum CodingKeys: String, CodingKey {
        case id, email, units
        case fullName = "full_name"
        case weekStart = "week_start"
        case timeFormat = "time_format"
        case notifyNewActivities = "notify_new_activities"
        case notifyAlways = "notify_always"
        case dailyStepGoal = "daily_step_goal"
    }
}

/// `PATCH /users/me/preferences`: only the fields set are sent.
public struct PreferencesUpdate: Encodable, Sendable, Equatable {
    public var units: String?
    public var notifyNewActivities: Bool?
    public var notifyAlways: Bool?
    /// `0` removes the goal.
    public var dailyStepGoal: Int?

    public init(
        units: String? = nil, notifyNewActivities: Bool? = nil, notifyAlways: Bool? = nil,
        dailyStepGoal: Int? = nil
    ) {
        self.units = units
        self.notifyNewActivities = notifyNewActivities
        self.notifyAlways = notifyAlways
        self.dailyStepGoal = dailyStepGoal
    }

    private enum CodingKeys: String, CodingKey {
        case units
        case notifyNewActivities = "notify_new_activities"
        case notifyAlways = "notify_always"
        case dailyStepGoal = "daily_step_goal"
    }
}

// MARK: - Activities

public struct ActivityDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var stravaID: Int64
    public var name: String?
    public var localName: String?
    public var presetName: String?
    public var sportType: String?
    public var startDate: Date?
    public var distanceMeters: Double?
    public var movingTimeSeconds: Int?
    public var elapsedTimeSeconds: Int?
    public var elevationGainMeters: Double?
    public var averageHeartrate: Double?
    public var gearID: String?
    /// Only known once the server has fetched the activity's full details; `nil` until then,
    /// even when Strava has one.
    public var description: String?
    public var commute: Bool?
    public var trainer: Bool?
    public var attribution: String?
    public var genericName: Bool?
    /// What it's missing, by the rules of a new activity's notification (the server's 0.47.0):
    /// a run `shoes` and `name`, a workout `preset`, yoga `name`. `nil` from an older server.
    public var missing: [String]?

    /// What the app shows: a local rename wins over Strava's name.
    public var displayName: String {
        localName ?? name ?? "Untitled activity"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, attribution, description, commute, trainer, missing
        case stravaID = "strava_id"
        case localName = "local_name"
        case presetName = "preset_name"
        case sportType = "sport_type"
        case startDate = "start_date"
        case distanceMeters = "distance_m"
        case movingTimeSeconds = "moving_time_s"
        case elapsedTimeSeconds = "elapsed_time_s"
        case elevationGainMeters = "total_elevation_gain_m"
        case averageHeartrate = "average_heartrate"
        case gearID = "gear_id"
        case genericName = "generic_name"
    }
}

public struct ActivityPage: Codable, Sendable, Equatable {
    public var items: [ActivityDTO]
    public var total: Int
    public var limit: Int
    public var offset: Int
}

public struct ActivityRename: Codable, Sendable, Equatable {
    public var name: String
    /// Rename on Strava too (needs the `activity:write` permission), or here only.
    public var strava: Bool
    /// `name` is one of the user's name presets.
    public var preset: Bool

    public init(name: String, strava: Bool, preset: Bool = false) {
        self.name = name
        self.strava = strava
        self.preset = preset
    }
}

// MARK: - Gear

/// A bike or pair of shoes from `GET /gear`, most recently used first.
public struct GearDTO: Codable, Sendable, Equatable, Identifiable {
    /// Strava's id: `g…` for shoes, `b…` for bikes.
    public var id: String
    /// `shoe`, `bike` or `other`.
    public var kind: String
    public var name: String?
    public var brandName: String?
    public var modelName: String?
    public var active: Bool
    /// The default of its kind.
    public var isDefault: Bool

    public init(
        id: String, kind: String, name: String?, brandName: String? = nil, modelName: String? = nil,
        active: Bool = true, isDefault: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.brandName = brandName
        self.modelName = modelName
        self.active = active
        self.isDefault = isDefault
    }

    /// Its name, or its brand and model when it has none.
    public var displayName: String {
        if let name, !name.isEmpty { return name }
        let made = [brandName, modelName].compactMap(\.self).joined(separator: " ")
        return made.isEmpty ? id : made
    }

    private enum CodingKeys: String, CodingKey {
        case kind, name, active
        case id = "strava_id"
        case brandName = "brand_name"
        case modelName = "model_name"
        case isDefault = "default"
    }
}

// MARK: - Apple Health

public struct MeasurementDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: String
    public var value: Double
    public var unit: String
    public var measuredAt: Date
    /// `health` (from Apple Health) or `manual`.
    public var source: String
    public var sourceName: String?
    public var sampleID: String?

    private enum CodingKeys: String, CodingKey {
        case id, kind, value, unit, source
        case measuredAt = "measured_at"
        case sourceName = "source_name"
        case sampleID = "sample_id"
    }
}

/// `POST /apple-health/measurements`: one added by hand. The app doesn't add any yet (see the
/// roadmap); the fake server takes it, as the real one does.
public struct MeasurementCreate: Codable, Sendable, Equatable {
    public var kind: String
    public var value: Double
    public var unit: String?
    public var measuredAt: Date?

    public init(kind: String, value: Double, unit: String?, measuredAt: Date?) {
        self.kind = kind
        self.value = value
        self.unit = unit
        self.measuredAt = measuredAt
    }

    private enum CodingKeys: String, CodingKey {
        case kind, value, unit
        case measuredAt = "measured_at"
    }
}

/// One day's totals from `GET /apple-health/daily`; `nil` for what wasn't sent.
public struct DayDTO: Codable, Sendable, Equatable {
    public var day: DayKey
    public var steps: Int?
    public var runningSteps: Int?
    public var walkingSteps: Int?
    public var walkingRunningDistanceMeters: Double?
    public var flightsClimbed: Int?
    public var activeEnergyKcal: Double?

    private enum CodingKeys: String, CodingKey {
        case day, steps
        case runningSteps = "running_steps"
        case walkingSteps = "walking_steps"
        case walkingRunningDistanceMeters = "walking_running_distance_m"
        case flightsClimbed = "flights_climbed"
        case activeEnergyKcal = "active_energy_kcal"
    }
}

/// One sample for `POST /apple-health/samples`.
public struct HealthSampleUpload: Codable, Sendable, Equatable {
    /// The HKSample's UUID: sending it again replaces it on the server.
    public var id: String?
    /// A kind (`weight`) or its HealthKit identifier.
    public var type: String
    public var value: Double
    public var unit: String?
    public var date: Date
    public var sourceName: String?

    public init(id: String?, type: String, value: Double, unit: String?, date: Date, sourceName: String?) {
        self.id = id
        self.type = type
        self.value = value
        self.unit = unit
        self.date = date
        self.sourceName = sourceName
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, value, unit, date
        case sourceName = "source_name"
    }
}

/// One day's total of one kind for `POST /apple-health/samples` (`daily`).
public struct DailyTotalUpload: Codable, Sendable, Equatable {
    public var type: String
    public var date: DayKey
    public var value: Double
    public var unit: String?

    public init(type: String, date: DayKey, value: Double, unit: String?) {
        self.type = type
        self.date = date
        self.value = value
        self.unit = unit
    }
}

public struct HealthUpload: Codable, Sendable, Equatable {
    public var samples: [HealthSampleUpload]
    /// Ids of samples deleted in Apple Health: deleted on the server too.
    public var deleted: [String]
    public var daily: [DailyTotalUpload]

    public init(samples: [HealthSampleUpload] = [], deleted: [String] = [], daily: [DailyTotalUpload] = []) {
        self.samples = samples
        self.deleted = deleted
        self.daily = daily
    }

    public var isEmpty: Bool { samples.isEmpty && deleted.isEmpty && daily.isEmpty }
}

public struct HealthUploadResult: Codable, Sendable, Equatable {
    public struct Refused: Codable, Sendable, Equatable {
        public var index: Int
        public var error: String
    }

    public struct Daily: Codable, Sendable, Equatable {
        public var stored: Int
        public var updated: Int
        public var unchanged: Int
        public var refused: [Refused]
    }

    public var stored: Int
    public var updated: Int
    public var unchanged: Int
    public var deleted: Int
    public var refused: [Refused]
    public var daily: Daily
}
