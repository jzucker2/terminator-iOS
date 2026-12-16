import Foundation

/// `GET /home` (the server's 0.52.0): its Home tab in one request. The app reads only what it
/// can't work out from its cache: the Strava account's freshness and the workout rotation.
/// The totals, the week's activities and what needs doing Home works out itself, from the cache,
/// so they show offline and with changes still queued.
public struct HomeDTO: Codable, Sendable, Equatable {
    /// The linked Strava account; nil when none is linked.
    public var strava: StravaAccountDTO?
    /// The workout rotation, when one is set up and shown on Home; nil otherwise.
    public var rotation: RotationStatusDTO?

    public init(strava: StravaAccountDTO?, rotation: RotationStatusDTO?) {
        self.strava = strava
        self.rotation = rotation
    }

    private enum CodingKeys: String, CodingKey {
        case strava, rotation
    }
}

/// How fresh the server's copy of the user's Strava activities is.
public struct StravaAccountDTO: Codable, Sendable, Equatable {
    /// When the last completed sync with Strava began.
    public var lastSyncedAt: Date?
    /// When the server last handled a webhook event from Strava for the user; nil until one.
    public var lastEventAt: Date?
    /// Whether the server gets Strava's webhook events (new activities within a minute or so).
    public var webhook: Bool

    public init(lastSyncedAt: Date?, lastEventAt: Date?, webhook: Bool) {
        self.lastSyncedAt = lastSyncedAt
        self.lastEventAt = lastEventAt
        self.webhook = webhook
    }

    /// When the server last heard from Strava: a webhook event or a sync, whichever was later.
    public var lastHeardFrom: Date? {
        [lastSyncedAt, lastEventAt].compactMap { $0 }.max()
    }

    private enum CodingKeys: String, CodingKey {
        case lastSyncedAt = "last_synced_at"
        case lastEventAt = "last_event_at"
        case webhook
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastSyncedAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        lastEventAt = try container.decodeIfPresent(Date.self, forKey: .lastEventAt)
        // Absent from an older server: no webhook, the server's default.
        webhook = try container.decodeIfPresent(Bool.self, forKey: .webhook) ?? false
    }
}

/// Yesterday, today and tomorrow in the workout rotation. Its dates are in the time zone the
/// request named (`tz`), or the server's `TIMEZONE` without one.
public struct RotationStatusDTO: Codable, Sendable, Equatable {
    public var yesterday: RotationDayDTO
    public var today: RotationDayDTO
    public var tomorrow: RotationDayDTO
    /// Workouts left out for now.
    public var paused: [String]

    public init(yesterday: RotationDayDTO, today: RotationDayDTO, tomorrow: RotationDayDTO, paused: [String] = []) {
        self.yesterday = yesterday
        self.today = today
        self.tomorrow = tomorrow
        self.paused = paused
    }

    private enum CodingKeys: String, CodingKey {
        case yesterday, today, tomorrow, paused
    }

    /// The three days, oldest first.
    public var days: [RotationDayDTO] { [yesterday, today, tomorrow] }
}

/// One date in the rotation: its rotation day's workouts, and which of them were done.
public struct RotationDayDTO: Codable, Sendable, Equatable {
    public var date: DayKey
    /// The rotation day (1 is the first); nil when nothing from the rotation was done (yesterday).
    public var rotationDay: Int?
    public var workouts: [String]
    public var done: [String]
    /// The Garmin devices that recorded this date's activities: Garmin asks for them to be named
    /// with what's built from them, as which workouts were done is.
    public var garminDevices: [String]

    public init(date: DayKey, rotationDay: Int?, workouts: [String], done: [String] = [], garminDevices: [String] = []) {
        self.date = date
        self.rotationDay = rotationDay
        self.workouts = workouts
        self.done = done
        self.garminDevices = garminDevices
    }

    private enum CodingKeys: String, CodingKey {
        case date, workouts, done
        case rotationDay = "rotation_day"
        case garminDevices = "garmin_devices"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(DayKey.self, forKey: .date)
        rotationDay = try container.decodeIfPresent(Int.self, forKey: .rotationDay)
        workouts = try container.decode([String].self, forKey: .workouts)
        done = try container.decodeIfPresent([String].self, forKey: .done) ?? []
        garminDevices = try container.decodeIfPresent([String].self, forKey: .garminDevices) ?? []
    }
}

public extension API {
    /// With `timeZone` (an IANA name, the phone's), the rotation's days are the phone's: its
    /// today is the phone's today. Without it they're the server's `TIMEZONE`'s, which can be a
    /// day off near midnight. A time zone the server doesn't know is a `422`.
    static func home(timeZone: String?) -> Endpoint<HomeDTO> {
        Endpoint(.get, "home", query: timeZone.map { [URLQueryItem(name: "tz", value: $0)] } ?? [])
    }
}
