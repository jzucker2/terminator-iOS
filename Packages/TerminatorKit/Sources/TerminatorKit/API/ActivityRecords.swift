import Foundation

/// `GET /activities/records` (the server's 0.77.0): your fastest best efforts at each distance
/// (Strava's 400m, 1K, 1 mile, 5K, ...: the fastest stretch of each inside a run), all time or in
/// one year. Built from the server's table of best efforts, not from what the phone caches, so
/// it's read from the server and kept as it answered (``CachedRecords``).
public struct ActivityRecordsDTO: Codable, Sendable, Equatable {
    /// Shortest first.
    public var distances: [Distance]
    /// Runs among those asked about with no full details stored, or outdated ones, so their best
    /// efforts may be missing or out of date (``API/runsWithoutDetails(limit:cursor:)`` lists them).
    public var runsWithoutDetails: Int
    /// The Garmin devices that recorded any effort listed, which Garmin asks to be named.
    public var garminDevices: [String]
    /// The years with best efforts, newest first, in the account's time zone, whatever the period
    /// asked for: the periods to offer, as the web app's Records page does.
    public var years: [Int]

    public init(distances: [Distance], runsWithoutDetails: Int = 0, garminDevices: [String] = [], years: [Int] = []) {
        self.distances = distances
        self.runsWithoutDetails = runsWithoutDetails
        self.garminDevices = garminDevices
        self.years = years
    }

    private enum CodingKeys: String, CodingKey {
        case distances, years
        case runsWithoutDetails = "runs_without_details"
        case garminDevices = "garmin_devices"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        distances = try container.decode([Distance].self, forKey: .distances)
        runsWithoutDetails = try container.decode(Int.self, forKey: .runsWithoutDetails)
        garminDevices = try container.decode([String].self, forKey: .garminDevices)
        // Every server the app supports sends them, but an answer the cache kept from a 0.77.0
        // server has none: it reads as none until Records reads it again, as it does on opening.
        years = try container.decodeIfPresent([Int].self, forKey: .years) ?? []
    }

    /// One distance, with its fastest efforts.
    public struct Distance: Codable, Sendable, Equatable, Identifiable {
        /// Strava's words: "5K", "1 mile", "Half-Marathon".
        public var name: String
        public var distanceMeters: Double
        /// Fastest first; a tie goes to the earlier run.
        public var efforts: [Effort]

        public var id: String { name }

        public init(name: String, distanceMeters: Double, efforts: [Effort]) {
            self.name = name
            self.distanceMeters = distanceMeters
            self.efforts = efforts
        }

        private enum CodingKeys: String, CodingKey {
            case name, efforts
            case distanceMeters = "distance_m"
        }
    }

    /// One effort, with the run it was in.
    public struct Effort: Codable, Sendable, Equatable {
        /// What records rank by, as the server does.
        public var elapsedTimeSeconds: Int
        /// Strava's rank of it among your own when it was recorded (1 to 3), or nil.
        public var prRank: Int?
        public var activityID: UUID
        /// As the activity shows it (a rename made on the server first).
        public var activityName: String?
        public var startDate: Date
        /// "Garmin Forerunner 265" for one recorded on a Garmin.
        public var attribution: String?

        public init(
            elapsedTimeSeconds: Int, prRank: Int? = nil, activityID: UUID, activityName: String? = nil, startDate: Date,
            attribution: String? = nil
        ) {
            self.elapsedTimeSeconds = elapsedTimeSeconds
            self.prRank = prRank
            self.activityID = activityID
            self.activityName = activityName
            self.startDate = startDate
            self.attribution = attribution
        }

        private enum CodingKeys: String, CodingKey {
            case attribution
            case elapsedTimeSeconds = "elapsed_time_s"
            case prRank = "pr_rank"
            case activityID = "activity_id"
            case activityName = "activity_name"
            case startDate = "start_date"
        }
    }
}

/// Which records: all time, or one calendar year.
public enum RecordsPeriod: Hashable, Sendable {
    case allTime
    case year(Int)

    /// How the cache keeps it apart from the others (``CachedRecords/period``).
    public var key: String {
        switch self {
        case .allTime: "all"
        case let .year(year): String(year)
        }
    }

    public var title: String {
        switch self {
        case .allTime: "All time"
        case let .year(year): String(year)
        }
    }

    /// `after` and `before` for a year, as dates without an offset, which the server reads in the
    /// account's time zone (its docs' "A year"), so a run on New Year's Eve counts where the web
    /// app's Records counts it.
    var query: [URLQueryItem] {
        guard case let .year(year) = self else { return [] }
        return [
            URLQueryItem(name: "after", value: String(format: "%04d-01-01", year)),
            URLQueryItem(name: "before", value: String(format: "%04d-01-01", year + 1))
        ]
    }

    /// All time, then the server's years (``ActivityRecordsDTO/years``), as it sent them.
    public static func offered(years: [Int]) -> [RecordsPeriod] {
        [.allTime] + years.map { .year($0) }
    }
}

public extension API {
    /// The fastest three efforts at each distance, in `period`. Online; the app keeps the answer.
    static func activityRecords(_ period: RecordsPeriod) -> Endpoint<ActivityRecordsDTO> {
        Endpoint(.get, "activities/records", query: period.query)
    }

    /// Runs with no full details stored, or outdated ones (`details=false`), in `period`: those
    /// whose best efforts its records may be missing, so the list matches its count. Newest first,
    /// a page at a time.
    static func runsWithoutDetails(_ period: RecordsPeriod = .allTime, limit: Int = 50, cursor: String? = nil) -> Endpoint<ActivityPage> {
        let sports = (SportGroup.named("Running")?.sportTypes ?? []).map { URLQueryItem(name: "sport_type", value: $0) }
        let page = [URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "details", value: "false")]
        let next = cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
        return Endpoint(.get, "activities", query: page + sports + period.query + next)
    }
}
