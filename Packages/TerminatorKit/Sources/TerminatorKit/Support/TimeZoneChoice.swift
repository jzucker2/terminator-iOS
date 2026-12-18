import Foundation

/// Settings' time zone choices (the server's 0.69.0): the server's own (`""`, as its `PATCH`
/// spells it), this phone's, and the account's if it's another (set on the web app, or on a phone
/// somewhere else).
public enum TimeZoneChoice {
    /// The choices, in order: the server's, the phone's, then the account's when it's neither.
    public static func options(account: String, phone: String = TimeZone.current.identifier) -> [String] {
        var options = ["", phone]
        if !options.contains(account) { options.append(account) }
        return options
    }

    /// How a choice reads: "The server's", "This phone's (Tokyo)", or the zone's city.
    public static func name(_ zone: String, phone: String = TimeZone.current.identifier) -> String {
        if zone.isEmpty { return "The server's" }
        let city = city(zone)
        return zone == phone ? "This phone's (\(city))" : city
    }

    /// "America/New_York" reads "New York"; a zone without a city ("UTC") reads as it is.
    static func city(_ zone: String) -> String {
        (zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " ")
    }
}
