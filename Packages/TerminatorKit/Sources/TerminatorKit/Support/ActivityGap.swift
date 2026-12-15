import Foundation

/// Something an activity is missing, as the server says (`missing`, its 0.47.0), by the rules of
/// a new activity's notification: a run's `shoes` (none, or the default ones) and `name` (still
/// Strava's), a workout's `preset` (not named with one), yoga's `name`.
public enum ActivityGap: String, CaseIterable, Sendable {
    case shoes, name, preset

    /// "Needs shoes and a name": what Home says about an activity.
    public static func summary(_ gaps: [ActivityGap]) -> String {
        let words = gaps.map { gap in
            switch gap {
            case .shoes: "shoes"
            case .name: "a name"
            case .preset: "a preset"
            }
        }
        return "Needs " + words.formatted(.list(type: .and))
    }
}
