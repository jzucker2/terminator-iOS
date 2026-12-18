import Foundation

/// What an activity's full details add beyond the three values every activity carries: its laps,
/// splits and best efforts, read from `raw` (Strava's own payload) on `GET /activities/{id}` and
/// `POST /activities/{id}/fetch-details`. Cached on the activity as JSON (SchemaV11, 0.24.0).
///
/// `raw` is Strava's, not the server's, so this reads it leniently: a key missing or of a shape
/// it doesn't expect leaves that list empty rather than failing the activity.
public struct ActivityDetails: Codable, Sendable, Equatable {
    public var laps: [Lap]
    /// A split per kilometre and per mile; the page shows the user's units' own.
    public var splitsMetric: [Split]
    public var splitsStandard: [Split]
    public var bestEfforts: [BestEffort]

    public init(laps: [Lap] = [], splitsMetric: [Split] = [], splitsStandard: [Split] = [], bestEfforts: [BestEffort] = []) {
        self.laps = laps
        self.splitsMetric = splitsMetric
        self.splitsStandard = splitsStandard
        self.bestEfforts = bestEfforts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        laps = (try? container.decode([Lap].self, forKey: .laps)) ?? []
        splitsMetric = (try? container.decode([Split].self, forKey: .splitsMetric)) ?? []
        splitsStandard = (try? container.decode([Split].self, forKey: .splitsStandard)) ?? []
        bestEfforts = (try? container.decode([BestEffort].self, forKey: .bestEfforts)) ?? []
    }

    /// Whether there's anything to show.
    public var isEmpty: Bool {
        laps.isEmpty && splitsMetric.isEmpty && splitsStandard.isEmpty && bestEfforts.isEmpty
    }

    /// The splits in the user's units: per kilometre, or per mile.
    public func splits(in units: UnitSystem) -> [Split] {
        units == .imperial ? splitsStandard : splitsMetric
    }

    private enum CodingKeys: String, CodingKey {
        case laps
        case splitsMetric = "splits_metric"
        case splitsStandard = "splits_standard"
        case bestEfforts = "best_efforts"
    }

    /// One lap, as the device recorded it (a lap button, or every kilometre or mile).
    public struct Lap: Codable, Sendable, Equatable {
        public var name: String?
        public var lapIndex: Int?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Double?
        public var elapsedTimeSeconds: Double?
        public var averageSpeed: Double?
        public var averageHeartrate: Double?
        public var elevationGainMeters: Double?

        public init(
            name: String? = nil, lapIndex: Int? = nil, distanceMeters: Double? = nil, movingTimeSeconds: Double? = nil,
            elapsedTimeSeconds: Double? = nil, averageSpeed: Double? = nil, averageHeartrate: Double? = nil,
            elevationGainMeters: Double? = nil
        ) {
            self.name = name
            self.lapIndex = lapIndex
            self.distanceMeters = distanceMeters
            self.movingTimeSeconds = movingTimeSeconds
            self.elapsedTimeSeconds = elapsedTimeSeconds
            self.averageSpeed = averageSpeed
            self.averageHeartrate = averageHeartrate
            self.elevationGainMeters = elevationGainMeters
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = container.lenient(String.self, .name)
            lapIndex = container.lenient(Int.self, .lapIndex)
            distanceMeters = container.lenient(Double.self, .distanceMeters)
            movingTimeSeconds = container.lenient(Double.self, .movingTimeSeconds)
            elapsedTimeSeconds = container.lenient(Double.self, .elapsedTimeSeconds)
            averageSpeed = container.lenient(Double.self, .averageSpeed)
            averageHeartrate = container.lenient(Double.self, .averageHeartrate)
            elevationGainMeters = container.lenient(Double.self, .elevationGainMeters)
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case lapIndex = "lap_index"
            case distanceMeters = "distance"
            case movingTimeSeconds = "moving_time"
            case elapsedTimeSeconds = "elapsed_time"
            case averageSpeed = "average_speed"
            case averageHeartrate = "average_heartrate"
            case elevationGainMeters = "total_elevation_gain"
        }
    }

    /// One kilometre or mile (the last one shorter).
    public struct Split: Codable, Sendable, Equatable {
        /// 1 for the first.
        public var split: Int?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Double?
        public var elapsedTimeSeconds: Double?
        public var averageSpeed: Double?
        public var averageHeartrate: Double?
        /// Metres gained (or lost, below zero) over the split.
        public var elevationDifferenceMeters: Double?

        /// What its row is called, under a "Km" or "Mi" column: its number (`position` when it has
        /// none), or for one shorter than the unit (the last, usually) its length in it, "0.04", so
        /// its pace isn't read as a whole one's. The length is written as `locale` writes numbers.
        public func label(position: Int, units: UnitSystem, locale: Locale = .current) -> String {
            let unit = units == .metric ? 1000 : 1609.344
            if let meters = distanceMeters, meters > 0, meters < unit * 0.95 {
                return (meters / unit).formatted(.number.precision(.fractionLength(2)).locale(locale))
            }
            return "\(split ?? position)"
        }

        public init(
            split: Int? = nil, distanceMeters: Double? = nil, movingTimeSeconds: Double? = nil,
            elapsedTimeSeconds: Double? = nil, averageSpeed: Double? = nil, averageHeartrate: Double? = nil,
            elevationDifferenceMeters: Double? = nil
        ) {
            self.split = split
            self.distanceMeters = distanceMeters
            self.movingTimeSeconds = movingTimeSeconds
            self.elapsedTimeSeconds = elapsedTimeSeconds
            self.averageSpeed = averageSpeed
            self.averageHeartrate = averageHeartrate
            self.elevationDifferenceMeters = elevationDifferenceMeters
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            split = container.lenient(Int.self, .split)
            distanceMeters = container.lenient(Double.self, .distanceMeters)
            movingTimeSeconds = container.lenient(Double.self, .movingTimeSeconds)
            elapsedTimeSeconds = container.lenient(Double.self, .elapsedTimeSeconds)
            averageSpeed = container.lenient(Double.self, .averageSpeed)
            averageHeartrate = container.lenient(Double.self, .averageHeartrate)
            elevationDifferenceMeters = container.lenient(Double.self, .elevationDifferenceMeters)
        }

        private enum CodingKeys: String, CodingKey {
            case split
            case distanceMeters = "distance"
            case movingTimeSeconds = "moving_time"
            case elapsedTimeSeconds = "elapsed_time"
            case averageSpeed = "average_speed"
            case averageHeartrate = "average_heartrate"
            case elevationDifferenceMeters = "elevation_difference"
        }
    }

    /// The fastest time over a standard distance within the activity ("5k", "1 mile").
    public struct BestEffort: Codable, Sendable, Equatable {
        public var name: String?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Double?
        public var elapsedTimeSeconds: Double?
        /// 1 for a personal record, 2 and 3 for the second and third best; nil otherwise.
        public var prRank: Int?

        public init(
            name: String? = nil, distanceMeters: Double? = nil, movingTimeSeconds: Double? = nil,
            elapsedTimeSeconds: Double? = nil, prRank: Int? = nil
        ) {
            self.name = name
            self.distanceMeters = distanceMeters
            self.movingTimeSeconds = movingTimeSeconds
            self.elapsedTimeSeconds = elapsedTimeSeconds
            self.prRank = prRank
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = container.lenient(String.self, .name)
            distanceMeters = container.lenient(Double.self, .distanceMeters)
            movingTimeSeconds = container.lenient(Double.self, .movingTimeSeconds)
            elapsedTimeSeconds = container.lenient(Double.self, .elapsedTimeSeconds)
            prRank = container.lenient(Int.self, .prRank)
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case distanceMeters = "distance"
            case movingTimeSeconds = "moving_time"
            case elapsedTimeSeconds = "elapsed_time"
            case prRank = "pr_rank"
        }
    }
}

private extension KeyedDecodingContainer {
    /// The value, or nil when it's missing, null or of another type.
    func lenient<Value: Decodable>(_ type: Value.Type, _ key: Key) -> Value? {
        guard let value = try? decodeIfPresent(type, forKey: key) else { return nil }
        return value
    }
}
