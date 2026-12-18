import Foundation

/// Sport types the server's web app counts together (`labels.SPORT_GROUPS`, in its `GET /labels`
/// as `sport_groups` since its 0.72.0): Home shows runs of every kind as one "Running", and
/// Activities' filter (with Totals) offers it as one choice. Copied here
/// rather than fetched, as its icons are; `ServerIconTests` holds the server's table. A group's
/// name is never one of Strava's sport types.
public struct SportGroup: Sendable, Equatable {
    public var name: String
    public var label: String
    /// A symbol in the server's `static/icons.svg` (`ServerIcon`).
    public var icon: String
    public var sportTypes: [String]

    public static let all: [SportGroup] = [
        SportGroup(name: "Running", label: "Running", icon: "run", sportTypes: ["Run", "TrailRun", "VirtualRun"])
    ]

    /// The group a sport type counts in, or the sport type itself (as the server's `group_of`).
    public static func countedAs(_ sport: String?) -> String? {
        guard let sport else { return nil }
        return all.first { $0.sportTypes.contains(sport) }?.name ?? sport
    }

    /// The groups a sport filter offers as a choice of their own, as the server's web app does
    /// (its `_group_counts`): each with more than one of its sport types among `present`, or
    /// already `chosen`. One type alone is already a choice by itself.
    public static func offered(among present: Set<String>, chosen: Set<String> = []) -> [SportGroup] {
        all.filter { group in
            group.sportTypes.filter(present.contains).count > 1 || chosen.contains(group.name)
        }
    }

    /// The group named `name`, if it is one.
    public static func named(_ name: String?) -> SportGroup? {
        all.first { $0.name == name }
    }
}
