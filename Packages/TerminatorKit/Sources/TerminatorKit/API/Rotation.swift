import Foundation

/// `GET`/`PUT /rotation/rules`: the days the user rotates through, each with its workouts (their
/// name presets, matched to activities by name), whether Home shows the rotation, and the
/// workouts paused for now. No days means no rotation. A `PUT` replaces the whole of it.
public struct RotationRules: Codable, Sendable, Equatable {
    public var days: [[String]]
    public var showOnHome: Bool
    /// Left out for a while (an injury, a break): they stay in their days but aren't planned.
    public var paused: [String]
    /// The routine (its id) of each workout that has one, for any of the user's name presets, in a
    /// day or not (the server's 0.95.0). Nil in a `PUT`: they stay as they are.
    public var routines: [String: UUID]?

    /// No rotation, as the server has before one is set up.
    public static let none = RotationRules(days: [])

    public init(days: [[String]], showOnHome: Bool = true, paused: [String] = [], routines: [String: UUID]? = nil) {
        self.days = days
        self.showOnHome = showOnHome
        self.paused = paused
        self.routines = routines
    }

    private enum CodingKeys: String, CodingKey {
        case days, paused, routines
        case showOnHome = "show_on_home"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        days = try container.decodeIfPresent([[String]].self, forKey: .days) ?? []
        showOnHome = try container.decodeIfPresent(Bool.self, forKey: .showOnHome) ?? true
        paused = try container.decodeIfPresent([String].self, forKey: .paused) ?? []
        routines = try container.decodeIfPresent([String: UUID].self, forKey: .routines)
    }

    public var isSetUp: Bool { !days.isEmpty }

    /// The routine `workout` is tied to, ignoring case and spacing as the server does.
    public func routine(for workout: String) -> UUID? {
        routines?.first { NamePresets.key($0.key) == NamePresets.key(workout) }?.value
    }

    /// Whether renaming or removing the preset `name` leaves its routine tied to nothing: the server
    /// ties them by name. `presets`: every preset after the change.
    public func losesRoutine(of name: String, presets: [String]) -> Bool {
        routine(for: name) != nil && !presets.contains { NamePresets.key($0) == NamePresets.key(name) }
    }

    /// Whether `workout` is paused, ignoring case and spacing as the server does.
    public func isPaused(_ workout: String) -> Bool {
        paused.contains { NamePresets.key($0) == NamePresets.key(workout) }
    }
}

public extension API {
    static func rotationRules() -> Endpoint<RotationRules> {
        Endpoint(.get, "rotation/rules")
    }

    /// Replaces the rotation whole, so sending it again (an answer lost) stores the same.
    static func setRotationRules(_ rules: RotationRules) -> Endpoint<RotationRules> {
        Endpoint(.put, "rotation/rules", json: rules)
    }
}
