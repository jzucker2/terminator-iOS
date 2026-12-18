import Foundation

/// One date of an injury's course (`GET /injuries/{id}/course`): its check-ins and that day's
/// activities. Dates are in the account's time zone on the server, else the server's.
public struct CourseDayDTO: Codable, Sendable, Equatable, Identifiable {
    public var date: DayKey
    /// Oldest first within the day.
    public var checkIns: [CheckInDTO]
    public var activities: [CourseActivityDTO]

    public var id: DayKey { date }

    public init(date: DayKey, checkIns: [CheckInDTO], activities: [CourseActivityDTO]) {
        self.date = date
        self.checkIns = checkIns
        self.activities = activities
    }

    private enum CodingKeys: String, CodingKey {
        case date, activities
        case checkIns = "check_ins"
    }
}

/// An activity in an injury's course: enough to list it and open it.
public struct CourseActivityDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// As shown: a rename made on the server if there is one.
    public var name: String?
    public var sportType: String?
    public var startDate: Date?
    /// "Garmin [device model]", which Garmin requires shown with its data.
    public var attribution: String?

    public init(id: UUID, name: String?, sportType: String?, startDate: Date?, attribution: String? = nil) {
        self.id = id
        self.name = name
        self.sportType = sportType
        self.startDate = startDate
        self.attribution = attribution
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, attribution
        case sportType = "sport_type"
        case startDate = "start_date"
    }
}

/// What an injury's course is narrowed to: sport types and name presets, each any of. Empty: all.
public struct CourseFilter: Sendable, Equatable, Hashable {
    public var sportTypes: Set<String>
    public var presets: Set<String>

    public init(sportTypes: Set<String> = [], presets: Set<String> = []) {
        self.sportTypes = sportTypes
        self.presets = presets
    }

    public var isEmpty: Bool { sportTypes.isEmpty && presets.isEmpty }

    /// `sport_type` and `preset`, each repeated, sorted so the same filter is the same request.
    var query: [URLQueryItem] {
        sportTypes.sorted().map { URLQueryItem(name: "sport_type", value: $0) }
            + presets.sorted().map { URLQueryItem(name: "preset", value: $0) }
    }
}

public extension API {
    /// An injury's course: each date with check-ins or activities, newest first. Every check-in;
    /// activities from its start to its end (or today), at most the last 366 days of that, only
    /// of the filter's sport types and presets if it has any. Online only: it isn't cached.
    static func injuryCourse(_ injuryID: UUID, filter: CourseFilter = CourseFilter()) -> Endpoint<[CourseDayDTO]> {
        Endpoint(.get, "injuries/\(injuryID.uuidString.lowercased())/course", query: filter.query)
    }
}
