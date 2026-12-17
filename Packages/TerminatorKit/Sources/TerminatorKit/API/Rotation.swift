import Foundation

/// `GET`/`PUT /rotation/rules`: the days the user rotates through, each with its workouts (their
/// name presets, matched to activities by name), whether Home shows the rotation, and the
/// workouts paused for now. No days means no rotation. A `PUT` replaces the whole of it.
public struct RotationRules: Codable, Sendable, Equatable {
    public var days: [[String]]
    public var showOnHome: Bool
    /// Left out for a while (an injury, a break): they stay in their days but aren't planned.
    public var paused: [String]

    /// No rotation, as the server has before one is set up.
    public static let none = RotationRules(days: [])

    public init(days: [[String]], showOnHome: Bool = true, paused: [String] = []) {
        self.days = days
        self.showOnHome = showOnHome
        self.paused = paused
    }

    private enum CodingKeys: String, CodingKey {
        case days, paused
        case showOnHome = "show_on_home"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        days = try container.decodeIfPresent([[String]].self, forKey: .days) ?? []
        showOnHome = try container.decodeIfPresent(Bool.self, forKey: .showOnHome) ?? true
        paused = try container.decodeIfPresent([String].self, forKey: .paused) ?? []
    }

    public var isSetUp: Bool { !days.isEmpty }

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
