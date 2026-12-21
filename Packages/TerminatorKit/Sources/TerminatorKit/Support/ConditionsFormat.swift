import Foundation

/// How an activity's weather and air quality read on its page, as the web app shows them
/// (its `activity.html`, "Conditions at the start"): each weather source's values in the user's
/// units, each air quality's AQI with its category and pollutant, and below them, each source's
/// credit, which Open-Meteo's licence (CC BY 4.0) and AirNow's terms ask for.
public enum ConditionsFormat {
    public static let openMeteoURL = URL(string: "https://open-meteo.com/")
    public static let camsURL = URL(string: "https://atmosphere.copernicus.eu/")

    /// A weather source's heading, when there's more than one to tell apart.
    public static func heading(_ weather: WeatherReading) -> String {
        switch weather.provider {
        case ConditionsProvider.nws: "Observed (National Weather Service)"
        case ConditionsProvider.openMeteo: "Modelled (Open-Meteo)"
        default: weather.source
        }
    }

    /// Its values that it has, as label and value, in the web app's order.
    public static func rows(_ weather: WeatherReading, units: UnitSystem) -> [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let description = weather.description, !description.isEmpty { rows.append(("Weather", description)) }
        if let celsius = weather.temperatureC {
            rows.append(("Temperature", DisplayFormat.temperature(celsius: celsius, system: units)))
        }
        if let humidity = weather.relativeHumidityPct { rows.append(("Humidity", "\(Int(humidity.rounded()))%")) }
        if let dewpoint = weather.dewpointC { rows.append(("Dew point", DisplayFormat.temperature(celsius: dewpoint, system: units))) }
        if let speed = weather.windSpeedMps {
            var wind = wind(metersPerSecond: speed, fromDegrees: weather.windDirectionDeg, units: units)
            if let gust = weather.windGustMps, gust > 0 { wind += ", gusts " + Self.wind(metersPerSecond: gust, units: units) }
            rows.append(("Wind", wind))
        }
        return rows
    }

    static let compass = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    /// `14 km/h NW` or `9 mph NW`: the speed, and where the wind comes from (none when calm).
    public static func wind(metersPerSecond speed: Double, fromDegrees degrees: Double? = nil, units: UnitSystem) -> String {
        let shown = units == .metric ? "\(Int((speed * 3.6).rounded())) km/h" : "\(Int((speed * 2.236936).rounded())) mph"
        guard let degrees, speed > 0 else { return shown }
        let point = Int((degrees / 45).rounded()) % 8
        return "\(shown) \(compass[(point + 8) % 8])"
    }

    /// An air quality reading's label: "Air quality", and its source when there's more than one.
    public static func label(_ air: AirQualityReading, among count: Int) -> String {
        guard count > 1 else { return "Air quality" }
        switch air.provider {
        case ConditionsProvider.airNow: return "Air quality (AirNow)"
        case ConditionsProvider.openMeteo: return "Air quality (Open-Meteo)"
        default: return "Air quality (\(air.source))"
        }
    }

    /// `AQI 40 Good (O3)`: the number, its category in words and the pollutant, so nothing rests
    /// on the colour alone.
    public static func value(_ air: AirQualityReading) -> String {
        "AQI \(air.aqi) \(air.category) (\(air.pollutant))"
    }

    /// A colour's red, green and blue, each from 0 to 1.
    public struct RGB: Equatable, Sendable {
        public var red, green, blue: Double
    }

    /// The EPA's colour for a category (1 Good to 6 Hazardous), as the web app shows it beside
    /// the number; nil for a number outside the scale.
    public static func color(category: Int) -> RGB? {
        let hex: [Int: Int] = [1: 0x00E400, 2: 0xFFFF00, 3: 0xFF7E00, 4: 0xFF0000, 5: 0x8F3F97, 6: 0x7E0023]
        guard let value = hex[category] else { return nil }
        return RGB(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// Each source's credit, one line each, weather first, with Open-Meteo's and CAMS's links.
    /// `time` shows a moment (the phone's zone, as the page's start time).
    public static func credits(_ conditions: ActivityConditions, time: (Date) -> String) -> [AttributedString] {
        conditions.weatherSources.map { credit($0, time: time) } + conditions.airQualitySources.map(credit)
    }

    static func credit(_ weather: WeatherReading, time: (Date) -> String) -> AttributedString {
        switch weather.provider {
        case ConditionsProvider.nws:
            var text = "Weather: National Weather Service"
            if let station = weather.stationID {
                text += ", station \(station)" + (weather.stationName.map { " (\($0))" } ?? "")
            }
            return AttributedString(text + ", observed \(time(weather.observedAt)).")
        case ConditionsProvider.openMeteo:
            return AttributedString("Weather: ") + openMeteo + AttributedString(" (CC BY 4.0), modelled for \(time(weather.observedAt)).")
        default:
            return AttributedString("Weather: \(weather.source), \(time(weather.observedAt)).")
        }
    }

    static func credit(_ air: AirQualityReading) -> AttributedString {
        let when = air.hourObserved.map { String(format: "%@ %02d:00", air.dateObserved, $0) + (air.localTimeZone.map { " \($0)" } ?? "") }
        switch air.provider {
        case ConditionsProvider.airNow:
            var text = "Air quality: AirNow"
            if let area = air.reportingArea { text += ", \(area)" + (air.stateCode.map { ", \($0)" } ?? "") }
            text += when.map { ", \($0)" } ?? ", the day's reading for \(air.dateObserved)"
            return AttributedString(text + " (preliminary data).")
        case ConditionsProvider.openMeteo:
            var cams = AttributedString("CAMS")
            cams.link = camsURL
            return AttributedString("Air quality: ") + openMeteo + AttributedString(" (CC BY 4.0), from ") + cams
                + AttributedString(" ENSEMBLE model data, \(when ?? air.dateObserved).")
        default:
            return AttributedString("Air quality: \(air.source), \(when ?? air.dateObserved).")
        }
    }

    private static var openMeteo: AttributedString {
        var text = AttributedString("Open-Meteo.com")
        text.link = openMeteoURL
        return text
    }
}
