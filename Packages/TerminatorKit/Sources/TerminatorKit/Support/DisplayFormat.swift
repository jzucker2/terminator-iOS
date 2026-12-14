import Foundation

/// Formats the API's SI values in the user's units.
public enum DisplayFormat {
    public static func distance(meters: Double, system: UnitSystem) -> String {
        switch system {
        case .metric:
            return "\((meters / 1000).formatted(.number.precision(.fractionLength(2)))) km"
        case .imperial:
            return "\((meters / 1609.344).formatted(.number.precision(.fractionLength(2)))) mi"
        }
    }

    public static func elevation(meters: Double, system: UnitSystem) -> String {
        switch system {
        case .metric:
            return "\(Int(meters.rounded())) m"
        case .imperial:
            return "\(Int((meters / 0.3048).rounded())) ft"
        }
    }

    /// `42:10` or `1:02:03`.
    public static func duration(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// Minutes per km or mile, as `5:12 /km`.
    public static func pace(meters: Double, seconds: Int, system: UnitSystem) -> String? {
        guard meters > 0, seconds > 0 else { return nil }
        let unitMeters = system == .metric ? 1000 : 1609.344
        let perUnit = Int((Double(seconds) / (meters / unitMeters)).rounded())
        return "\(duration(seconds: perUnit)) /\(system == .metric ? "km" : "mi")"
    }

    /// An SF Symbol for a Strava sport type.
    public static func symbol(forSport sport: String?) -> String {
        switch sport {
        case "Run", "TrailRun", "VirtualRun": "figure.run"
        case "Ride", "VirtualRide", "GravelRide", "MountainBikeRide", "EBikeRide": "figure.outdoor.cycle"
        case "Walk", "Hike": "figure.walk"
        case "Swim": "figure.pool.swim"
        case "Yoga": "figure.yoga"
        case "WeightTraining", "Workout", "Crossfit": "dumbbell"
        default: "figure.mixed.cardio"
        }
    }
}
