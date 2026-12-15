import Foundation

/// Links to Strava, for "View on Strava". Strava's API agreement asks apps showing its data to
/// link back to it, with its own words ("View on Strava") and colour.
public enum StravaLink {
    /// Strava's orange, from its brand guidelines.
    public static let orange = (red: 0xFC / 255.0, green: 0x52 / 255.0, blue: 0x00 / 255.0)

    /// The activity on Strava's site, which opens the Strava app when it's installed (a
    /// universal link) and the browser otherwise.
    public static func activity(_ stravaID: Int64) -> URL {
        URL(string: "https://www.strava.com/activities/\(stravaID)")!
    }
}
