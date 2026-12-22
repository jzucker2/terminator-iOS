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
    /// This install's id (`client_id`, the server's 0.49.0), so a login retried after a lost answer
    /// gets the same device back rather than a second one.
    public var clientID: String?

    public init(
        name: String, appVersion: String?, pushToken: String? = nil, pushSandbox: Bool, platform: String = "ios",
        pushPayloadVersion: Int? = PushPayload.supportedVersion, clientID: String? = nil
    ) {
        self.name = name
        self.platform = platform
        self.appVersion = appVersion
        self.pushToken = pushToken
        self.pushSandbox = pushSandbox
        self.pushPayloadVersion = pushPayloadVersion
        self.clientID = clientID
    }

    private enum CodingKeys: String, CodingKey {
        case name, platform
        case appVersion = "app_version"
        case pushToken = "push_token"
        case pushSandbox = "push_sandbox"
        case pushPayloadVersion = "push_payload_version"
        case clientID = "client_id"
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
    /// A Strava sync's: whether the job answered with gets everything (the server's 0.73.0),
    /// whatever was asked: one already under way may be an ordinary update. Nil for other jobs,
    /// and for a sync another request is still queueing (`GET /jobs/{id}` says, once it's in).
    public var full: Bool?

    public init(jobID: String, status: String, alreadyQueued: Bool, full: Bool? = nil) {
        self.jobID = jobID
        self.status = status
        self.alreadyQueued = alreadyQueued
        self.full = full
    }

    private enum CodingKeys: String, CodingKey {
        case status, full
        case jobID = "job_id"
        case alreadyQueued = "already_queued"
    }
}

/// `GET /jobs/{id}`: a background job's state, as RQ names it (`queued`, `started`, `deferred`,
/// `scheduled`, `finished`, `failed`, `stopped`, `canceled`), and the first line of its error when
/// it failed. Of its `result`, only a "Look up missing" job's is read (``lookup``).
public struct JobStatusDTO: Codable, Sendable, Equatable {
    public var jobID: String
    public var status: String
    public var error: String?
    /// A Strava sync's, as in ``JobAccepted``: what it decided when it started (before that,
    /// what it will do). Nil for other jobs.
    public var full: Bool?
    /// A finished "Look up missing" job's result: what it queued. Nil for other jobs (whose
    /// results are other shapes) and before it finishes.
    public var lookup: ConditionsLookupResult?

    public init(jobID: String, status: String, error: String? = nil, full: Bool? = nil, lookup: ConditionsLookupResult? = nil) {
        self.jobID = jobID
        self.status = status
        self.error = error
        self.full = full
        self.lookup = lookup
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        jobID = try container.decode(String.self, forKey: .jobID)
        status = try container.decode(String.self, forKey: .status)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        full = try container.decodeIfPresent(Bool.self, forKey: .full)
        // Each kind of job has its own result (a string, a count, a list): only this one's is wanted.
        lookup = try? container.decodeIfPresent(ConditionsLookupResult.self, forKey: .lookup)
    }

    private enum CodingKeys: String, CodingKey {
        case status, error, full
        case jobID = "job_id"
        case lookup = "result"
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
    /// When the server last fetched its full details from Strava; nil when it has only Strava's
    /// summary (no calories, laps or description).
    public var detailsFetchedAt: Date?
    // What its full details add (nil until fetched): on every activity the server sends.
    /// Strava's estimate; 0 when it had none.
    public var caloriesKcal: Double?
    /// From the recording device's sensor.
    public var averageTempC: Double?
    /// The athlete's own rating, 1 (easy) to 10.
    public var perceivedExertion: Double?
    /// Laps, splits and best efforts, from `raw`: only `GET /activities/{id}` and
    /// `fetch-details` send it, and only full details have them. Nil from a page or `/changes`.
    public var details: ActivityDetails?
    /// What it's missing, by the rules of a new activity's notification: a run `shoes`, `name`
    /// and `stretch`, a workout `preset`, yoga `name`. Values the app doesn't know are kept and
    /// shown as nothing (``ActivityGap``).
    public var missing: [String] = []
    /// Strava's route, in Google's encoded polyline format (``RoutePolyline``); nil without one.
    public var summaryPolyline: String?
    /// Its weather and air quality in a few figures (the server's 0.87.0); nil when none was found.
    public var conditionsSummary: ConditionsSummaryDTO?

    /// What the app shows: a local rename wins over Strava's name.
    public var displayName: String {
        localName ?? name ?? "Untitled activity"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, attribution, description, commute, trainer, missing
        case stravaID = "strava_id"
        case localName = "local_name"
        case presetName = "preset_name"
        case summaryPolyline = "summary_polyline"
        case conditionsSummary = "conditions_summary"
        case sportType = "sport_type"
        case startDate = "start_date"
        case distanceMeters = "distance_m"
        case movingTimeSeconds = "moving_time_s"
        case elapsedTimeSeconds = "elapsed_time_s"
        case elevationGainMeters = "total_elevation_gain_m"
        case averageHeartrate = "average_heartrate"
        case gearID = "gear_id"
        case genericName = "generic_name"
        case detailsFetchedAt = "details_fetched_at"
        case caloriesKcal = "calories_kcal"
        case averageTempC = "average_temp_c"
        case perceivedExertion = "perceived_exertion"
        case details = "raw"
    }
}

/// A page of `GET /activities`. `total` counts every activity; `next_cursor` (the server's
/// 0.73.0) is sent back as `cursor` for the next page, and is null on the last.
public struct ActivityPage: Codable, Sendable, Equatable {
    public var items: [ActivityDTO]
    public var total: Int
    public var nextCursor: String?

    public init(items: [ActivityDTO], total: Int, nextCursor: String? = nil) {
        self.items = items
        self.total = total
        self.nextCursor = nextCursor
    }

    private enum CodingKeys: String, CodingKey {
        case items, total
        case nextCursor = "next_cursor"
    }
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
    /// The phone's id for one added here (its local id), to find it again by.
    public var clientID: String?

    private enum CodingKeys: String, CodingKey {
        case id, kind, value, unit, source
        case measuredAt = "measured_at"
        case sourceName = "source_name"
        case sampleID = "sample_id"
        case clientID = "client_id"
    }
}

/// One kind from `GET /apple-health/kinds`.
public struct MeasurementKindDTO: Codable, Sendable, Equatable {
    /// The server's kind: `weight`, `waist`, ... (see ``HealthMeasurementKind``).
    public var kind: String
    /// For a `keep` goal: a change no bigger than this, in the kind's stored unit, counts as kept.
    public var keepWithin: Double

    public init(kind: String, keepWithin: Double) {
        self.kind = kind
        self.keepWithin = keepWithin
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case keepWithin = "keep_within"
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
