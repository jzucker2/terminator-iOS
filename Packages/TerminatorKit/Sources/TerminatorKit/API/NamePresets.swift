import Foundation

/// `GET /users/me/name-presets`: the user's quick names for renaming, by Strava sport type
/// ("Workout": ["Leg Day", ...]). `defaults` is true until they change them.
public struct NamePresets: Codable, Sendable, Equatable {
    public var presets: [String: [String]]
    public var defaults: Bool

    public init(presets: [String: [String]], defaults: Bool) {
        self.presets = presets
        self.defaults = defaults
    }

    private enum CodingKeys: String, CodingKey {
        case presets, defaults
    }

    /// The presets offered for a sport type, in the user's order.
    public func forSport(_ sport: String?) -> [String] { presets[sport ?? ""] ?? [] }

    /// The preset `name` is, of any sport type, ignoring case and spacing as the server does
    /// (`presets.find`), spelled as in the presets; nil if it's not one. A name typed that's a
    /// preset is sent as one, as the server would read it.
    public func find(_ name: String) -> String? {
        let wanted = Self.key(name)
        return presets.values.joined().first { Self.key($0) == wanted }
    }

    /// What makes two names the same preset: spacing and case don't count (the server's `key`).
    public static func key(_ name: String) -> String { ActivityName.tidy(name).lowercased() }
}

/// `PUT /users/me/name-presets/{sport_type}`'s body: one sport type's names, in order.
public struct NamePresetNames: Codable, Sendable, Equatable {
    public var names: [String]

    public init(names: [String]) {
        self.names = names
    }

    private enum CodingKeys: String, CodingKey {
        case names
    }
}

public extension NamePresets {
    /// The server's limits (its `services/presets.py`), checked here too so the editor can say
    /// so before sending.
    static let maxNamesPerSport = 30
    static let maxSports = 50
    static let maxNameLength = 255

    /// Sport types with names, in the server's order (by sport type).
    var sports: [String] { presets.keys.sorted() }

    /// `names` as the server stores them: tidied as renames are, without blanks or repeats
    /// (exact repeats once tidied, as its `clean` drops), in the order given.
    static func cleaned(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.map(ActivityName.tidy).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
