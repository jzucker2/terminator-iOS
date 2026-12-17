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
