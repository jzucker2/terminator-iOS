import Foundation

/// The server web app's own icons (its `static/icons.svg`, copied into the app's asset catalog
/// under `ServerIcon/`), and which one each sport type, gear kind and name preset gets: a copy
/// of its `app/services/labels.py`, so the app and the web app look alike. `ServerIconTests` holds the
/// server's tables; when they change, change these and copy the new SVGs.
///
/// Icons are decorative: the sport type or gear kind is always written beside them, so views
/// hide them from VoiceOver.
public enum ServerIcon {
    /// What a sport type the server hasn't given an icon gets.
    public static let generic = "activity"

    public static let sports: [String: String] = {
        var icons: [String: String] = [:]
        func add(_ sports: [String], _ icon: String) { for sport in sports { icons[sport] = icon } }
        add(["Run", "TrailRun", "VirtualRun"], "run")
        add(["Walk"], "walk")
        add(["Hike", "RockClimbing"], "hike")
        add([
            "Ride", "MountainBikeRide", "GravelRide", "EBikeRide", "EMountainBikeRide", "VirtualRide",
            "Velomobile", "Handcycle"
        ], "ride")
        add(["Swim"], "swim")
        add(["WeightTraining", "Crossfit"], "weights")
        add(["Workout", "HighIntensityIntervalTraining"], "workout")
        add(["Yoga", "Pilates"], "yoga")
        add(["Rowing", "VirtualRow", "Canoeing", "Kayaking", "StandUpPaddling"], "paddle")
        add(["AlpineSki", "BackcountrySki", "NordicSki", "Snowboard", "Snowshoe"], "snow")
        return icons
    }()

    public static let gear: [String: String] = ["shoe": "shoe", "bike": "ride", "other": "gear-other"]

    /// The server's default name presets, by name. Other presets have no icon.
    public static let presets: [String: String] = [
        "Planks & Abs": "plank", "Back & Bis": "curl", "Chest & Tris": "bench", "Leg Day": "squat",
        "Post Run Stretch": "stretch"
    ]

    /// Every icon in the asset catalog.
    public static let all = [
        "run", "walk", "ride", "hike", "swim", "weights", "workout", "yoga", "paddle", "snow", "activity",
        "shoe", "gear-other", "plank", "curl", "bench", "squat", "stretch"
    ]

    /// The asset catalog's name for an icon.
    public static func asset(_ icon: String) -> String { "ServerIcon/" + icon }

    /// A sport type's icon, or a group's (``SportGroup``: "Running").
    public static func forSport(_ sport: String?) -> String {
        asset(sports[sport ?? ""] ?? SportGroup.named(sport)?.icon ?? generic)
    }

    public static func forGear(kind: String?) -> String { asset(gear[kind ?? ""] ?? "gear-other") }

    public static func forPreset(_ name: String?) -> String? { presets[name ?? ""].map(asset) }

    /// An activity's icon in a list: its name preset's, if it has one (renamed with it, or named
    /// like it, as the web app checks: `preset_name or shown_name`), else its sport's.
    public static func forActivity(sport: String?, presetName: String?, name: String?) -> String {
        forPreset(presetName ?? name) ?? forSport(sport)
    }
}
