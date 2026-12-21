import Foundation

/// The fake server's weather and air quality (the server's 0.84.0 to 0.86.0): what each activity's
/// `GET /activities/{id}/conditions` answers, which sources `GET /client-config` offers, and the
/// "Look up missing" job.
public struct FakeConditions: Sendable {
    /// Each activity's answer; one not here has none (nothing looked up, or nothing found).
    public var byActivity: [UUID: ActivityConditions] = [:]
    /// As a server with all three set up and on, and the server's default reach for each.
    public var offered = ClientConditions(
        weather: ConditionsSource(daysBack: 3), airQuality: ConditionsSource(daysBack: 365),
        openMeteo: ConditionsSource(daysBack: 730)
    )
    /// "Look up missing"'s job while it's queued, which the server answers again rather than
    /// queueing another; and how many times it was asked for.
    public var lookupJobID: String?
    public var lookupsAsked = 0
    /// What a lookup job answers once it's finished (`GET /jobs/{id}`'s `result`).
    public var lookupResult = ConditionsLookupResult(activities: 2, queued: 3)
}

extension FakeTerminatorServer {
    /// `GET /activities/{id}/conditions` and `POST /activities/conditions/lookup-missing`; nil
    /// for any other request.
    func routeConditions(method: String, parts: [String], state: inout State) throws -> (Int, Data?)? {
        switch (method, parts.count, parts.last) {
        case ("POST", 3, "lookup-missing") where parts[1] == "conditions":
            state.conditions.lookupsAsked += 1
            if let job = state.conditions.lookupJobID, state.jobs[job] == "queued" {
                return (202, try encoder.encode(ConditionsLookupQueued(jobID: job, alreadyQueued: true)))
            }
            let job = "conditions-\(state.conditions.lookupsAsked)"
            state.conditions.lookupJobID = job
            state.jobs[job] = "queued"
            return (202, try encoder.encode(ConditionsLookupQueued(jobID: job)))
        case ("GET", 3, "conditions"):
            guard let id = UUID(uuidString: parts[1]), state.activities.contains(where: { $0.id == id }) else {
                return (404, try encoder.encode(["detail": "Activity not found"]))
            }
            return (200, try encoder.encode(state.conditions.byActivity[id] ?? ActivityConditions()))
        default:
            return nil
        }
    }
}

public extension FakeTerminatorServer {
    /// The sample user with every source on, and the sample's first run with an answer from each,
    /// as the server's docs' example has them (made-up values).
    static func addSampleConditions(_ state: inout State) {
        state.user.lookUpWeather = true
        state.user.lookUpAirQuality = true
        state.user.lookUpOpenMeteo = true
        guard let run = state.activities.first, let start = run.startDate else { return }
        let conditions = sampleConditions(at: start)
        state.conditions.byActivity[run.id] = conditions
        // The summary the server sends with the run, from the same readings (its 0.87.0).
        state.activities[0].conditionsSummary = ConditionsSummaryDTO.of(conditions)
    }

    /// NWS's and Open-Meteo's weather, and AirNow's and Open-Meteo's air quality, at `start`'s
    /// minute (a reading's time is a whole one, which the cache keeps to the second).
    static func sampleConditions(at start: Date) -> ActivityConditions {
        let start = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 60).rounded(.down) * 60)
        let day = start.formatted(.iso8601.year().month().day())
        return ActivityConditions(
            weatherSources: [
                WeatherReading(
                    provider: ConditionsProvider.nws, source: "National Weather Service", observedAt: start,
                    stationID: "KXMP", stationName: "Example Field", description: "Clear", temperatureC: 8.3,
                    dewpointC: 3.1, relativeHumidityPct: 70, windSpeedMps: 1.1, windDirectionDeg: 0
                ),
                WeatherReading(
                    provider: ConditionsProvider.openMeteo, source: "Open-Meteo.com (CC BY 4.0), modelled", observedAt: start,
                    description: "Clear", temperatureC: 8.2, dewpointC: 3.2, relativeHumidityPct: 71, windSpeedMps: 1.2,
                    windGustMps: 2.5, windDirectionDeg: 5
                )
            ],
            airQualitySources: [
                AirQualityReading(
                    provider: ConditionsProvider.airNow, source: "AirNow (preliminary data)", dateObserved: day, aqi: 40,
                    category: "Good", categoryNumber: 1, pollutant: "O3", reportingArea: "Example City", stateCode: "CA"
                ),
                AirQualityReading(
                    provider: ConditionsProvider.openMeteo, source: "Open-Meteo.com (CC BY 4.0), CAMS ENSEMBLE model data",
                    dateObserved: day, aqi: 67, category: "Moderate", categoryNumber: 2, pollutant: "PM2.5",
                    hourObserved: 8, localTimeZone: "GMT-8"
                )
            ]
        )
    }
}
