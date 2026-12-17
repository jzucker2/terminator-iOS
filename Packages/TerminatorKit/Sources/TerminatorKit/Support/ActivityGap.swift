import Foundation

/// Something an activity is missing, as the server says (`missing`, its 0.47.0), by the rules of
/// a new activity's notification: a run's `shoes` (none, or the default ones) and `name` (still
/// Strava's), a workout's `preset` (not named with one), yoga's `name`; and a run's `stretch`
/// (the server's 0.56.0: no workout with "stretch" in its name started within the user's window
/// after it).
public enum ActivityGap: String, CaseIterable, Sendable {
    case shoes, name, preset, stretch

    /// Where Home sends a tap on an activity that needs something.
    public enum Fix: Sendable, Equatable {
        /// Edit, for its shoes.
        case edit
        /// Rename, for its name or preset.
        case rename
        /// Its page: a stretch is another activity (a workout named with "stretch"), not a
        /// change to this one.
        case open
    }

    /// What fixes the first thing missing that a change to this activity can fix.
    public static func fix(for gaps: [ActivityGap]) -> Fix {
        switch gaps.first(where: { $0 != .stretch }) {
        case .shoes: .edit
        case .name, .preset: .rename
        case .stretch, nil: .open
        }
    }

    /// "Needs shoes and a name": what Home says about an activity.
    public static func summary(_ gaps: [ActivityGap]) -> String {
        let words = gaps.map { gap in
            switch gap {
            case .shoes: "shoes"
            case .name: "a name"
            case .preset: "a preset"
            case .stretch: "a stretch"
            }
        }
        return "Needs " + words.formatted(.list(type: .and))
    }
}
