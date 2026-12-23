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
    /// Check-ins added since (they're never edited), each with its injury's id: stored by id
    /// under their injury (the server's 0.66.0).
    public var checkIns: [CheckInChangeDTO]
    /// The user's own exercises and their versions of the library's that changed, and those of the
    /// library's whose changes were undone, as they came (the server's 0.96.0, with the four below).
    public var exercises: [ExerciseDTO]
    /// The library itself changed: read it again.
    public var refetchExercises: Bool
    /// Changed since, or shown differently: an exercise in it renamed or deleted, its activity deleted.
    public var workouts: [WorkoutDTO]
    /// More changed than are sent, so `workouts` is empty: read them again. The rest still applies.
    public var refetchWorkouts: Bool
    /// The whole list if anything in it changed, else nil.
    public var routines: [RoutineDTO]?
    public var deleted: Deleted

    public struct Deleted: Codable, Sendable, Equatable {
        public var activities: [UUID]
        public var measurements: [UUID]
        public var days: [DayKey]
        /// Check-ins deleted on their own. Those deleted with their injury aren't listed: the
        /// injury leaving `injuries` says so.
        public var checkIns: [UUID]
        /// The user's own: undoing their changes to one of the library's is in `exercises`.
        public var exercises: [UUID]
        public var workouts: [UUID]

        public init(
            activities: [UUID] = [], measurements: [UUID] = [], days: [DayKey] = [], checkIns: [UUID] = [],
            exercises: [UUID] = [], workouts: [UUID] = []
        ) {
            self.activities = activities
            self.measurements = measurements
            self.days = days
            self.checkIns = checkIns
            self.exercises = exercises
            self.workouts = workouts
        }

        enum CodingKeys: String, CodingKey {
            case activities, measurements, days, exercises, workouts
            case checkIns = "check_ins"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            activities = try container.decodeIfPresent([UUID].self, forKey: .activities) ?? []
            measurements = try container.decodeIfPresent([UUID].self, forKey: .measurements) ?? []
            days = try container.decodeIfPresent([DayKey].self, forKey: .days) ?? []
            checkIns = try container.decodeIfPresent([UUID].self, forKey: .checkIns) ?? []
            exercises = try container.decodeIfPresent([UUID].self, forKey: .exercises) ?? []
            workouts = try container.decodeIfPresent([UUID].self, forKey: .workouts) ?? []
        }
    }

    public init(
        cursor: String, reset: Bool = false, refetchActivities: Bool = false, activities: [ActivityDTO] = [],
        measurements: [MeasurementDTO] = [], days: [DayDTO] = [], gear: [GearDTO]? = nil, injuries: [InjuryDTO]? = nil,
        checkIns: [CheckInChangeDTO] = [], exercises: [ExerciseDTO] = [], refetchExercises: Bool = false,
        workouts: [WorkoutDTO] = [], refetchWorkouts: Bool = false, routines: [RoutineDTO]? = nil, deleted: Deleted = Deleted()
    ) {
        self.cursor = cursor
        self.reset = reset
        self.refetchActivities = refetchActivities
        self.activities = activities
        self.measurements = measurements
        self.days = days
        self.gear = gear
        self.injuries = injuries
        self.checkIns = checkIns
        self.exercises = exercises
        self.refetchExercises = refetchExercises
        self.workouts = workouts
        self.refetchWorkouts = refetchWorkouts
        self.routines = routines
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case cursor, reset, activities, measurements, days, gear, injuries, exercises, workouts, routines, deleted
        case refetchActivities = "refetch_activities"
        case refetchExercises = "refetch_exercises"
        case refetchWorkouts = "refetch_workouts"
        case checkIns = "check_ins"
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
        checkIns = try container.decodeIfPresent([CheckInChangeDTO].self, forKey: .checkIns) ?? []
        exercises = try container.decodeIfPresent([ExerciseDTO].self, forKey: .exercises) ?? []
        refetchExercises = try container.decodeIfPresent(Bool.self, forKey: .refetchExercises) ?? false
        workouts = try container.decodeIfPresent([WorkoutDTO].self, forKey: .workouts) ?? []
        refetchWorkouts = try container.decodeIfPresent(Bool.self, forKey: .refetchWorkouts) ?? false
        routines = try container.decodeIfPresent([RoutineDTO].self, forKey: .routines)
        deleted = try container.decodeIfPresent(Deleted.self, forKey: .deleted) ?? Deleted()
    }
}

/// A check-in in `/changes`: as `GET /injuries/{id}` gives it, with its injury's id.
public struct CheckInChangeDTO: Codable, Sendable, Equatable {
    public var injuryID: UUID
    public var checkIn: CheckInDTO

    public init(injuryID: UUID, checkIn: CheckInDTO) {
        self.injuryID = injuryID
        self.checkIn = checkIn
    }

    private enum CodingKeys: String, CodingKey {
        case injuryID = "injury_id"
    }

    public init(from decoder: any Decoder) throws {
        checkIn = try CheckInDTO(from: decoder)
        injuryID = try decoder.container(keyedBy: CodingKeys.self).decode(UUID.self, forKey: .injuryID)
    }

    public func encode(to encoder: any Encoder) throws {
        try checkIn.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(injuryID, forKey: .injuryID)
    }
}

public extension API {
    /// What changed since `since`; nil asks for a `reset` (everything).
    static func changes(since: String?) -> Endpoint<ChangesDTO> {
        Endpoint(.get, "changes", query: since.map { [URLQueryItem(name: "since", value: $0)] } ?? [])
    }
}

/// The last `/changes` cursor, by server and account, and the other cursors a pull leaves to
/// go on from (by name: where the next older page of activities starts). Kept in UserDefaults:
/// not secret (they say only where a list was read up to), and losing one costs a pull again.
/// Forgotten on log out.
public final class ChangesCursors: @unchecked Sendable {
    private let defaults: UserDefaults?
    /// Renamed when an update needs a full pull, which the old cursor would skip:
    /// - `changesCursors` until 0.19.0: a cursor from then may predate the server's recording
    ///   check-ins' deletions (its 0.66.0);
    /// - `changesCursors.v2` until 0.23.0: activities cached before it have no
    ///   `detailsFetchedAt` (SchemaV10), and `/changes` would bring it only for those changed
    ///   since, so every other one would offer to get its full details;
    /// - `changesCursors.v3` until 0.24.0: activities cached before it have no calories,
    ///   temperature or perceived exertion (SchemaV11), and the profile no time zone;
    /// - `changesCursors.v4` until 0.41.0: activities cached before it have no route (SchemaV15).
    /// - `changesCursors.v5` until 0.42.0: activities cached before it have no conditions summary
    ///   (SchemaV16);
    /// - `changesCursors.v6` until 0.49.0: a cursor from then is newer than changes to exercises,
    ///   workouts and routines that the app never looked at.
    private let key = "changesCursors.v7"
    private let lock = NSLock()
    private var memory: [String: String] = [:]

    /// In `defaults`, or only in memory (tests) when nil.
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        defaults?.removeObject(forKey: "changesCursors")
        defaults?.removeObject(forKey: "changesCursors.v2")
        defaults?.removeObject(forKey: "changesCursors.v3")
        defaults?.removeObject(forKey: "changesCursors.v4")
        defaults?.removeObject(forKey: "changesCursors.v5")
        defaults?.removeObject(forKey: "changesCursors.v6")
    }

    public static func inMemory() -> ChangesCursors { ChangesCursors(defaults: nil) }

    public func cursor(server: URL, user: UUID) -> String? {
        cursor(nil, server: server, user: user)
    }

    public func set(_ cursor: String, server: URL, user: UUID) {
        set(cursor, name: nil, server: server, user: user)
    }

    /// One of the other cursors, by its name; nil `name` is `/changes`'.
    public func cursor(_ name: String?, server: URL, user: UUID) -> String? {
        lock.withLock { all()[Self.slot(server, user, name)] }
    }

    /// Keeps it, or forgets it when nil.
    public func set(_ cursor: String?, name: String?, server: URL, user: UUID) {
        lock.withLock {
            var cursors = all()
            cursors[Self.slot(server, user, name)] = cursor
            store(cursors)
        }
    }

    /// On log out.
    public func forgetAll() {
        lock.withLock { store([:]) }
    }

    /// The server's own time zone (``SyncEngine/serverTimeZone(server:user:)``): kept here since
    /// it too is a server's and forgotten on log out, but it isn't a cursor.
    static let serverTimeZoneName = "server-time-zone"

    /// So the next pull brings everything: every cursor, but not the server's time zone.
    func forgetWhatsPulled() {
        lock.withLock { store(all().filter { $0.key.hasSuffix(" " + Self.serverTimeZoneName) }) }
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

    private static func slot(_ server: URL, _ user: UUID, _ name: String?) -> String {
        "\(server.absoluteString) \(user.uuidString.lowercased())" + (name.map { " \($0)" } ?? "")
    }
}
