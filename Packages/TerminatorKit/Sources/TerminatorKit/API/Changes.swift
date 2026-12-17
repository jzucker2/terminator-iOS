import Foundation

/// `GET /changes?since=` (the server's 0.55.0): only what changed since the last pull. Apply
/// `deleted` first, then the rest, and keep `cursor` once everything is stored.
public struct ChangesDTO: Codable, Sendable, Equatable {
    /// Sent as `since` next time. Opaque.
    public var cursor: String
    /// Nothing else is filled in: pull everything the usual way, then keep this `cursor` (taken
    /// before that pull, so nothing in between is missed). Without `since`, with one too old
    /// or not this server's, or when too much changed to send.
    public var reset: Bool
    /// What every activity's `missing` depends on changed (name presets, default gear, the
    /// stretch switch): pull activities again. The rest still applies.
    public var refetchActivities: Bool
    /// Changed since, each whole: they replace what's cached.
    public var activities: [ActivityDTO]
    public var measurements: [MeasurementDTO]
    public var days: [DayDTO]
    /// The whole list if anything in it changed, else nil: what isn't in it was deleted.
    public var gear: [GearDTO]?
    public var injuries: [InjuryDTO]?
    public var deleted: Deleted

    public struct Deleted: Codable, Sendable, Equatable {
        public var activities: [UUID]
        public var measurements: [UUID]
        public var days: [DayKey]

        public init(activities: [UUID] = [], measurements: [UUID] = [], days: [DayKey] = []) {
            self.activities = activities
            self.measurements = measurements
            self.days = days
        }

        enum CodingKeys: String, CodingKey {
            case activities, measurements, days
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            activities = try container.decodeIfPresent([UUID].self, forKey: .activities) ?? []
            measurements = try container.decodeIfPresent([UUID].self, forKey: .measurements) ?? []
            days = try container.decodeIfPresent([DayKey].self, forKey: .days) ?? []
        }
    }

    public init(
        cursor: String, reset: Bool = false, refetchActivities: Bool = false, activities: [ActivityDTO] = [],
        measurements: [MeasurementDTO] = [], days: [DayDTO] = [], gear: [GearDTO]? = nil, injuries: [InjuryDTO]? = nil,
        deleted: Deleted = Deleted()
    ) {
        self.cursor = cursor
        self.reset = reset
        self.refetchActivities = refetchActivities
        self.activities = activities
        self.measurements = measurements
        self.days = days
        self.gear = gear
        self.injuries = injuries
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case cursor, reset, activities, measurements, days, gear, injuries, deleted
        case refetchActivities = "refetch_activities"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try container.decode(String.self, forKey: .cursor)
        reset = try container.decodeIfPresent(Bool.self, forKey: .reset) ?? false
        refetchActivities = try container.decodeIfPresent(Bool.self, forKey: .refetchActivities) ?? false
        activities = try container.decodeIfPresent([ActivityDTO].self, forKey: .activities) ?? []
        measurements = try container.decodeIfPresent([MeasurementDTO].self, forKey: .measurements) ?? []
        days = try container.decodeIfPresent([DayDTO].self, forKey: .days) ?? []
        gear = try container.decodeIfPresent([GearDTO].self, forKey: .gear)
        injuries = try container.decodeIfPresent([InjuryDTO].self, forKey: .injuries)
        deleted = try container.decodeIfPresent(Deleted.self, forKey: .deleted) ?? Deleted()
    }
}

public extension API {
    /// What changed since `since`; nil asks for a `reset` (everything).
    static func changes(since: String?) -> Endpoint<ChangesDTO> {
        Endpoint(.get, "changes", query: since.map { [URLQueryItem(name: "since", value: $0)] } ?? [])
    }
}

/// The last `/changes` cursor, by server and account. Kept in UserDefaults: not secret (it says
/// only when the last pull was), and the server answers `reset` to one it no longer takes, so
/// losing it costs one full pull. Forgotten on log out.
public final class ChangesCursors: @unchecked Sendable {
    private let defaults: UserDefaults?
    private let key = "changesCursors"
    private let lock = NSLock()
    private var memory: [String: String] = [:]

    /// In `defaults`, or only in memory (tests) when nil.
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    public static func inMemory() -> ChangesCursors { ChangesCursors(defaults: nil) }

    public func cursor(server: URL, user: UUID) -> String? {
        lock.withLock { all()[Self.slot(server, user)] }
    }

    public func set(_ cursor: String, server: URL, user: UUID) {
        lock.withLock {
            var cursors = all()
            cursors[Self.slot(server, user)] = cursor
            store(cursors)
        }
    }

    public func forgetAll() {
        lock.withLock { store([:]) }
    }

    private func all() -> [String: String] {
        guard let defaults else { return memory }
        return defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    private func store(_ cursors: [String: String]) {
        guard let defaults else { memory = cursors; return }
        if cursors.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(cursors, forKey: key)
        }
    }

    private static func slot(_ server: URL, _ user: UUID) -> String {
        "\(server.absoluteString) \(user.uuidString.lowercased())"
    }
}
