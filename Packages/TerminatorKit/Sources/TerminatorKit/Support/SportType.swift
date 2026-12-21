import Foundation

/// Strava's sport types, as the server accepts them in `PATCH /activities/{id}` (its
/// `SPORT_TYPES`, from stravalib). The server has no endpoint that lists them, so they're kept
/// here; one Strava adds later is still shown, by its raw value, but can't be picked until it's
/// added here.
public enum SportType {
    /// The runs, as the server groups them (`push.RUN_SPORTS`): what gets a distance in a list.
    public static let runs: Set<String> = ["Run", "TrailRun", "VirtualRun"]

    public static func isRun(_ sport: String?) -> Bool { runs.contains(sport ?? "") }

    /// The sport types done in each kind of gear, as the server's `GEAR_SPORTS` (its 0.90.0, sent
    /// as each gear kind's `sport_types` in `GET /labels`; copied in `ServerIconTests`). A sport type
    /// in none is done without gear (a workout, yoga).
    public static let gearSports: [String: Set<String>] = [
        "shoe": ["Run", "TrailRun", "VirtualRun", "Walk", "Hike"],
        "bike": ["Ride", "GravelRide", "MountainBikeRide", "EBikeRide", "EMountainBikeRide", "VirtualRide", "Handcycle", "Velomobile"]
    ]

    /// The kind of gear a sport is done in, or nil for none: the quick menu offers only that kind.
    /// The edit sheet offers everything, as the server's edit form does, since the sport can change there.
    public static func gearKind(_ sport: String?) -> String? {
        gearSports.first { $0.value.contains(sport ?? "") }?.key
    }

    public static let all: [String] = [
        "AlpineSki", "BackcountrySki", "Badminton", "Basketball", "Canoeing", "Cricket", "Crossfit", "Dance",
        "EBikeRide", "EMountainBikeRide", "Elliptical", "Golf", "GravelRide", "Handcycle",
        "HighIntensityIntervalTraining", "Hike", "IceSkate", "InlineSkate", "Kayaking", "Kitesurf",
        "MountainBikeRide", "NordicSki", "Padel", "PhysicalTherapy", "Pickleball", "Pilates", "Racquetball",
        "Ride", "RockClimbing", "RollerSki", "Rowing", "Run", "Sail", "Skateboard", "Snowboard", "Snowshoe",
        "Soccer", "Squash", "StairStepper", "StandUpPaddling", "Surfing", "Swim", "TableTennis", "Tennis",
        "TrailRun", "Velomobile", "VirtualRide", "VirtualRow", "VirtualRun", "Volleyball", "Walk",
        "WeightTraining", "Wheelchair", "Windsurf", "Workout", "Yoga"
    ]

    /// The ones most activities are, shown first when picking.
    public static let common: [String] = ["Run", "TrailRun", "Walk", "Hike", "Ride", "Swim", "WeightTraining", "Workout", "Yoga"]

    /// "TrailRun" as "Trail Run", as the server's web app writes it (`labels.sport_label`): a
    /// space between a lower-case letter and a capital, and before a capital that starts a word
    /// after capitals ("EBikeRide" as "E Bike Ride").
    public static func displayName(_ sport: String?) -> String {
        guard let sport, !sport.isEmpty else { return "Other" }
        if let group = SportGroup.named(sport) { return group.label }
        let letters = Array(sport)
        var name = ""
        for (index, letter) in letters.enumerated() {
            if index > 0, letter.isUppercase {
                let before = letters[index - 1]
                let startsWord = before.isUppercase && index + 1 < letters.count && letters[index + 1].isLowercase
                if before.isLowercase || startsWord { name.append(" ") }
            }
            name.append(letter)
        }
        return name
    }
}
