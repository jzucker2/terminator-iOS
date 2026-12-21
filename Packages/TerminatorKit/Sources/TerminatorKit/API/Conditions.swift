import Foundation

/// `GET /activities/{id}/conditions` (the server's 0.84.0): the weather and air quality at an
/// activity's start, as each source the server asked found them. Looked up by the server after
/// the activity synced, for users who turned a source on (``UserDTO/lookUpWeather``, ...), and
/// never part of `GET /changes`, so the activity's page reads it and the cache keeps the answer
/// (``CachedActivity/conditions``). The server's `weather` and `air_quality` (NWS's and AirNow's
/// only, kept for older clients) aren't read: the lists have them too.
public struct ActivityConditions: Codable, Sendable, Equatable {
    /// Observations first (the National Weather Service), then Open-Meteo's model. Often one, or
    /// none: outside the US only Open-Meteo has an answer, and most users have one source on.
    public var weatherSources: [WeatherReading]
    /// The same: AirNow's observation first, then Open-Meteo's model.
    public var airQualitySources: [AirQualityReading]

    public init(weatherSources: [WeatherReading] = [], airQualitySources: [AirQualityReading] = []) {
        self.weatherSources = weatherSources
        self.airQualitySources = airQualitySources
    }

    /// Nothing was found, or nothing was looked up (lookups off, an indoor or older activity).
    public var isEmpty: Bool { weatherSources.isEmpty && airQualitySources.isEmpty }

    private enum CodingKeys: String, CodingKey {
        case weatherSources = "weather_sources"
        case airQualitySources = "air_quality_sources"
    }
}

/// Where a reading came from, as the server names it (`provider`).
public enum ConditionsProvider {
    /// The National Weather Service: an observation from the station nearest the start.
    public static let nws = "nws"
    /// The EPA's AirNow: an observation from the nearest monitors. Its data is preliminary.
    public static let airNow = "airnow"
    /// Open-Meteo: a model's value for the nearest hour at the start, anywhere in the world.
    /// Its data is under CC BY 4.0, which asks for it to be credited where it's shown.
    public static let openMeteo = "open_meteo"
}

/// The weather at the start, from one source. SI units, as the server sends them; any value
/// the source didn't give is nil.
public struct WeatherReading: Codable, Sendable, Equatable {
    /// ``ConditionsProvider``'s `nws` or `open_meteo`; another, from a newer server, is shown
    /// by its `source`.
    public var provider: String
    /// The source's name and terms, as the server words them: "National Weather Service".
    public var source: String
    /// NWS's station (`KCQT`), and its name; nil from Open-Meteo, which has no station.
    public var stationID: String?
    public var stationName: String?
    /// When it was observed (NWS), or the hour the model's value is for (Open-Meteo).
    public var observedAt: Date
    /// "Clear", "Partly Cloudy".
    public var description: String?
    public var temperatureC: Double?
    public var dewpointC: Double?
    public var relativeHumidityPct: Double?
    public var windSpeedMps: Double?
    public var windGustMps: Double?
    /// Where the wind comes from, in degrees clockwise from north.
    public var windDirectionDeg: Double?

    public init(
        provider: String, source: String, observedAt: Date, stationID: String? = nil, stationName: String? = nil,
        description: String? = nil, temperatureC: Double? = nil, dewpointC: Double? = nil,
        relativeHumidityPct: Double? = nil, windSpeedMps: Double? = nil, windGustMps: Double? = nil,
        windDirectionDeg: Double? = nil
    ) {
        self.provider = provider
        self.source = source
        self.observedAt = observedAt
        self.stationID = stationID
        self.stationName = stationName
        self.description = description
        self.temperatureC = temperatureC
        self.dewpointC = dewpointC
        self.relativeHumidityPct = relativeHumidityPct
        self.windSpeedMps = windSpeedMps
        self.windGustMps = windGustMps
        self.windDirectionDeg = windDirectionDeg
    }

    private enum CodingKeys: String, CodingKey {
        case provider, source, description
        case stationID = "station_id"
        case stationName = "station_name"
        case observedAt = "observed_at"
        case temperatureC = "temperature_c"
        case dewpointC = "dewpoint_c"
        case relativeHumidityPct = "relative_humidity_pct"
        case windSpeedMps = "wind_speed_mps"
        case windGustMps = "wind_gust_mps"
        case windDirectionDeg = "wind_direction_deg"
    }
}

/// The air quality at the start, from one source, as a US AQI (the EPA's scale, whichever the
/// source): the highest of the pollutants', and the one it came from.
public struct AirQualityReading: Codable, Sendable, Equatable {
    /// ``ConditionsProvider``'s `airnow` or `open_meteo`.
    public var provider: String
    /// The source's name and terms, as the server words them: "AirNow (preliminary data)".
    public var source: String
    /// The local day it's for, as the server sends it (`2026-12-18`): kept as text, since it's
    /// the day where the activity was, not a moment.
    public var dateObserved: String
    /// The local hour (0 to 23) of an hourly reading, in `localTimeZone`; nil for AirNow's
    /// reading of a whole day (an activity looked up more than about two hours after it).
    public var hourObserved: Int?
    /// AirNow's own name for the zone ("PST"), or for Open-Meteo the activity's UTC offset
    /// ("GMT-8"), or "GMT" where the offset isn't whole hours. Nil with no hour.
    public var localTimeZone: String?
    public var aqi: Int
    /// The EPA's words: "Good", "Moderate", ...
    public var category: String
    /// 1 (Good) to 6 (Hazardous), the EPA's colours' order.
    public var categoryNumber: Int
    /// "PM2.5", "O3".
    public var pollutant: String
    /// AirNow's monitoring area or site, and its state; nil from Open-Meteo.
    public var reportingArea: String?
    public var stateCode: String?

    public init(
        provider: String, source: String, dateObserved: String, aqi: Int, category: String, categoryNumber: Int,
        pollutant: String, hourObserved: Int? = nil, localTimeZone: String? = nil, reportingArea: String? = nil,
        stateCode: String? = nil
    ) {
        self.provider = provider
        self.source = source
        self.dateObserved = dateObserved
        self.aqi = aqi
        self.category = category
        self.categoryNumber = categoryNumber
        self.pollutant = pollutant
        self.hourObserved = hourObserved
        self.localTimeZone = localTimeZone
        self.reportingArea = reportingArea
        self.stateCode = stateCode
    }

    private enum CodingKeys: String, CodingKey {
        case provider, source, aqi, category, pollutant
        case dateObserved = "date_observed"
        case hourObserved = "hour_observed"
        case localTimeZone = "local_time_zone"
        case categoryNumber = "category_number"
        case reportingArea = "reporting_area"
        case stateCode = "state_code"
    }
}

/// What a "Look up missing" job queued (its `result`, the server's `followups.lookup_missing`):
/// the lookups it queued, for how many activities, those over the hour's number for older days
/// (`deferred`, left for a later press), and those asked in the last 30 days that found nothing
/// (`tried_before`, not asked again). It ends once they're queued, not once they're done.
public struct ConditionsLookupResult: Codable, Sendable, Equatable {
    public var activities: Int
    public var queued: Int
    public var deferred: Int
    public var triedBefore: Int

    public init(activities: Int, queued: Int, deferred: Int = 0, triedBefore: Int = 0) {
        self.activities = activities
        self.queued = queued
        self.deferred = deferred
        self.triedBefore = triedBefore
    }

    private enum CodingKeys: String, CodingKey {
        case activities, queued, deferred
        case triedBefore = "tried_before"
    }

    /// What Settings says once the job has queued them. `activities` counts those with a lookup
    /// queued or deferred, so it's said apart from what was queued.
    public var message: String {
        var parts: [String] = []
        if activities > 0 {
            parts.append(activities == 1 ? "1 activity was missing some." : "\(activities) activities were missing some.")
        }
        if queued > 0 {
            parts.append("Queued \(queued == 1 ? "1 lookup" : "\(queued) lookups"): each activity shows them once found.")
        }
        if deferred > 0 {
            let older = deferred == 1 ? "1 older one waits" : "\(deferred) older ones wait"
            parts.append("\(older) for a later hour: look up again then.")
        }
        if parts.isEmpty {
            parts.append("Nothing to look up.")
        }
        if triedBefore > 0 {
            let asked = triedBefore == 1 ? "1 was" : "\(triedBefore) were"
            parts.append("\(asked) looked up in the last 30 days without finding any, so not again.")
        }
        return parts.joined(separator: " ")
    }
}

/// `POST /activities/conditions/lookup-missing`'s `202`: the job that looks up what's missing.
/// One at a time: while one waits, the server answers it again with `alreadyQueued`.
public struct ConditionsLookupQueued: Codable, Sendable, Equatable {
    public var jobID: String
    public var status: String
    public var alreadyQueued: Bool

    public init(jobID: String, status: String = "queued", alreadyQueued: Bool = false) {
        self.jobID = jobID
        self.status = status
        self.alreadyQueued = alreadyQueued
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case jobID = "job_id"
        case alreadyQueued = "already_queued"
    }
}

/// `conditions` in `GET /client-config` (the server's 0.86.0): which weather and air quality
/// sources the server offers, by the user's switch that turns each on.
public struct ClientConditions: Codable, Sendable, Equatable {
    /// The National Weather Service's weather (``UserDTO/lookUpWeather``).
    public var weather: ConditionsSource
    /// AirNow's air quality (``UserDTO/lookUpAirQuality``).
    public var airQuality: ConditionsSource
    /// Open-Meteo's of both (``UserDTO/lookUpOpenMeteo``).
    public var openMeteo: ConditionsSource

    public init(weather: ConditionsSource, airQuality: ConditionsSource, openMeteo: ConditionsSource) {
        self.weather = weather
        self.airQuality = airQuality
        self.openMeteo = openMeteo
    }

    private enum CodingKeys: String, CodingKey {
        case weather
        case airQuality = "air_quality"
        case openMeteo = "open_meteo"
    }
}

/// One source, as the server offers it.
public struct ConditionsSource: Codable, Sendable, Equatable {
    /// The server has it set up; without it, its switch is hidden, as the web app hides it.
    public var configured: Bool
    /// One of the server's admins hasn't turned it off for everyone.
    public var enabled: Bool
    /// Both: lookups happen for users who turned it on.
    public var on: Bool
    /// How old an activity may be for its lookups, in days: "Look up missing" reaches this far.
    public var daysBack: Int

    public init(configured: Bool = true, enabled: Bool = true, daysBack: Int = 3) {
        self.configured = configured
        self.enabled = enabled
        on = configured && enabled
        self.daysBack = daysBack
    }

    private enum CodingKeys: String, CodingKey {
        case configured, enabled, on
        case daysBack = "days_back"
    }
}

public extension API {
    /// An activity's weather and air quality at its start, from each source.
    static func activityConditions(_ id: UUID) -> Endpoint<ActivityConditions> {
        Endpoint(.get, "activities/\(id.uuidString.lowercased())/conditions")
    }

    /// Queues lookups for recent outdoor activities without them, for the sources the user has
    /// on. Reads what the server stores, never Strava. Online only: it's a request to act now.
    static func lookUpMissingConditions() -> Endpoint<ConditionsLookupQueued> {
        Endpoint(.post, "activities/conditions/lookup-missing")
    }
}

/// The user's three switches for weather and air quality, in Settings' order.
public enum ConditionsChoice: String, CaseIterable, Sendable, Identifiable {
    /// The National Weather Service's weather (`look_up_weather`).
    case weather = "look_up_weather"
    /// AirNow's air quality (`look_up_air_quality`).
    case airQuality = "look_up_air_quality"
    /// Open-Meteo's of both, for whichever of the two is on (`look_up_open_meteo`).
    case openMeteo = "look_up_open_meteo"

    public var id: String { rawValue }

    /// Its source in `GET /client-config`'s `conditions`.
    public func source(in conditions: ClientConditions) -> ConditionsSource {
        switch self {
        case .weather: conditions.weather
        case .airQuality: conditions.airQuality
        case .openMeteo: conditions.openMeteo
        }
    }
}
