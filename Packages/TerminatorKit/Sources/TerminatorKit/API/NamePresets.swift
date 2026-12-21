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

/// A change to one sport type's names, made offline and queued (``OutboxOperation/changeNamePresets(_:)``):
/// its names replaced, in order, or none (the sport removed, as the server takes an empty list).
/// Going back to the defaults isn't one: only the server knows them, so that's sent at once.
public struct NamePresetChange: Codable, Sendable, Equatable {
    public var sport: String
    /// Cleaned (``NamePresets/cleaned(_:)``); empty removes the sport type.
    public var names: [String]

    public init(sport: String, names: [String]) {
        self.sport = sport
        self.names = NamePresets.cleaned(names)
    }

    private enum CodingKeys: String, CodingKey {
        case sport, names
    }

    /// Why the server would refuse it, as its `services/presets.py` says, checked before it's
    /// queued so the editor says so at once.
    public struct Problem: Error, Equatable, LocalizedError {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// The change, or why the server would refuse it on top of `presets` (as shown, with what's
    /// queued).
    public func checked(against presets: NamePresets) throws(Problem) -> NamePresetChange {
        guard !ActivityName.tidy(sport).isEmpty else { throw Problem(message: "Choose a sport type.") }
        if names.contains(where: { $0.count > NamePresets.maxNameLength }) {
            throw Problem(message: "Names can be at most \(NamePresets.maxNameLength) characters.")
        }
        if names.count > NamePresets.maxNamesPerSport {
            throw Problem(message: "At most \(NamePresets.maxNamesPerSport) names per sport type.")
        }
        if presets.applying(self).presets.count > NamePresets.maxSports {
            throw Problem(message: "Presets for at most \(NamePresets.maxSports) sport types.")
        }
        return self
    }
}

public extension NamePresets {
    /// The presets with `change` made: the server's answer to it, but for `defaults`, which turns
    /// false as the server's does once they're changed.
    func applying(_ change: NamePresetChange) -> NamePresets {
        var changed = self
        changed.presets[change.sport] = change.names.isEmpty ? nil : change.names
        if changed.presets != presets { changed.defaults = false }
        return changed
    }
}
