import Foundation

/// An activity's weather and air quality in a few figures, for a row (the server's 0.87.0, on every
/// activity it sends): one reading of each, the server's pick, the first of its sources in the
/// order the activity's page shows them (observations, then Open-Meteo's). Each half is all nil
/// without its reading. Its `weatherSource` and `airQualitySource` are the credits to show beside
/// the figures, as the server words them.
public struct ConditionsSummaryDTO: Codable, Sendable, Equatable {
    public var temperatureC: Double?
    public var description: String?
    public var weatherProvider: String?
    public var weatherSource: String?
    public var aqi: Int?
    /// 1 (Good) to 6 (Hazardous), the EPA's, as ``ConditionsFormat/color(category:)`` colours it.
    public var aqiCategoryNumber: Int?
    public var airQualityProvider: String?
    public var airQualitySource: String?

    public init(
        temperatureC: Double? = nil, description: String? = nil, weatherProvider: String? = nil,
        weatherSource: String? = nil, aqi: Int? = nil, aqiCategoryNumber: Int? = nil,
        airQualityProvider: String? = nil, airQualitySource: String? = nil
    ) {
        self.temperatureC = temperatureC
        self.description = description
        self.weatherProvider = weatherProvider
        self.weatherSource = weatherSource
        self.aqi = aqi
        self.aqiCategoryNumber = aqiCategoryNumber
        self.airQualityProvider = airQualityProvider
        self.airQualitySource = airQualitySource
    }

    /// As the server makes it from an activity's readings: the first of each; nil without either.
    public static func of(_ conditions: ActivityConditions) -> ConditionsSummaryDTO? {
        let weather = conditions.weatherSources.first, air = conditions.airQualitySources.first
        guard weather != nil || air != nil else { return nil }
        return ConditionsSummaryDTO(
            temperatureC: weather?.temperatureC, description: weather?.description,
            weatherProvider: weather?.provider, weatherSource: weather?.source,
            aqi: air?.aqi, aqiCategoryNumber: air?.categoryNumber,
            airQualityProvider: air?.provider, airQualitySource: air?.source
        )
    }

    private enum CodingKeys: String, CodingKey {
        case description, aqi
        case temperatureC = "temperature_c"
        case weatherProvider = "weather_provider"
        case weatherSource = "weather_source"
        case aqiCategoryNumber = "aqi_category_number"
        case airQualityProvider = "air_quality_provider"
        case airQualitySource = "air_quality_source"
    }
}
