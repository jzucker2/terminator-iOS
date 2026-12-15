import Foundation

/// Strava's sport types, as the server accepts them in `PATCH /activities/{id}` (its
/// `SPORT_TYPES`, from stravalib). The server has no endpoint that lists them, so they're kept
/// here; one Strava adds later is still shown, by its raw value, but can't be picked until it's
/// added here.
public enum SportType {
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

    /// "TrailRun" as "Trail run". Strava's names are camel case, so a space goes before each
    /// capital that starts a word.
    public static func displayName(_ sport: String) -> String {
        switch sport {
        case "EBikeRide": return "E-bike ride"
        case "EMountainBikeRide": return "E-mountain bike ride"
        case "HighIntensityIntervalTraining": return "HIIT"
        default: break
        }
        var words: [String] = []
        for character in sport {
            if character.isUppercase || words.isEmpty {
                words.append(String(character))
            } else {
                words[words.count - 1].append(character)
            }
        }
        guard let first = words.first else { return sport }
        return ([first] + words.dropFirst().map { $0.lowercased() }).joined(separator: " ")
    }
}
