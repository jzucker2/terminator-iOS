import Foundation

// Reading what SchemaV14 (0.40.0) added: an activity's weather and air quality, and the profile's
// three switches that look them up. Here, as ``CachedActivity``'s file is at its length limit.
public extension CachedActivity {
    /// The weather and air quality at its start, as the server last answered; nil before.
    var conditions: ActivityConditions? {
        conditionsData.flatMap { try? JSONCoding.makeDecoder().decode(ActivityConditions.self, from: $0) }
    }

    /// SchemaV16 (0.42.0): the server's few figures for a row; nil when it sent none.
    var conditionsSummary: ConditionsSummaryDTO? {
        conditionsSummaryData.flatMap { try? JSONCoding.makeDecoder().decode(ConditionsSummaryDTO.self, from: $0) }
    }
}

public extension CachedProfile {
    /// Whether a weather and air quality switch is on; nil until the first pull after 0.40.0.
    func looksUp(_ choice: ConditionsChoice) -> Bool? {
        switch choice {
        case .weather: lookUpWeather
        case .airQuality: lookUpAirQuality
        case .openMeteo: lookUpOpenMeteo
        }
    }
}
