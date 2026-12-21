import Foundation

// What a row shows of an activity's conditions summary (the server's 0.87.0): the figures, and
// the credit beside them, in the server's words.
public extension ConditionsFormat {
    /// `8 °C Clear`: the temperature in the user's units and the weather in words, whichever it
    /// has; nil with neither.
    static func weather(_ summary: ConditionsSummaryDTO, units: UnitSystem) -> String? {
        let parts = [
            summary.temperatureC.map { DisplayFormat.temperature(celsius: $0, system: units) },
            summary.description.flatMap { $0.isEmpty ? nil : $0 }
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// `AQI 57 Moderate`: the number and its category in words, so nothing rests on the colour
    /// beside it alone; nil without a number.
    static func airQuality(_ summary: ConditionsSummaryDTO) -> String? {
        guard let aqi = summary.aqi else { return nil }
        return (["AQI \(aqi)"] + [summary.aqiCategoryNumber.flatMap(category)].compactMap { $0 }).joined(separator: " ")
    }

    /// The EPA's name for a category, 1 (Good) to 6 (Hazardous); nil outside the scale.
    static func category(_ number: Int) -> String? {
        let names = [1: "Good", 2: "Moderate", 3: "Unhealthy for Sensitive Groups", 4: "Unhealthy", 5: "Very Unhealthy",
                     6: "Hazardous"]
        return names[number]
    }

    /// The sources of the figures shown, as the server names them, weather first, each once:
    /// Open-Meteo's licence and AirNow ask for their credit wherever their figures show.
    static func credit(_ summary: ConditionsSummaryDTO) -> String? {
        var names: [String] = []
        if weather(summary, units: .metric) != nil, let source = summary.weatherSource, !source.isEmpty { names.append(source) }
        if airQuality(summary) != nil, let source = summary.airQualitySource, !source.isEmpty, !names.contains(source) {
            names.append(source)
        }
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }
}
