import Foundation

/// The fake server's weather and air quality (the server's 0.84.0 to 0.88.0): what each activity's
/// `GET /activities/{id}/conditions` answers, which sources `GET /client-config` offers, and the
/// "Look up missing" job and where its lookups have got to.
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
    /// Whether "Look up missing" has been pressed (or was before, for a test that starts there):
    /// until it is, where its lookups have got to answers `404`, as the server's.
    public var lookupPressed = false
    /// What `GET /activities/conditions/lookup-missing` answers, in turn, the last again once
    /// they're used up; `queueing` is the press's job's, while it's queued or started. By default
    /// the press's three lookups, one running, then all three run with two found.
    public var lookupProgress = [
        ConditionsLookupProgress(lookups: 3, waiting: 2, running: 1, done: false),
        ConditionsLookupProgress(
            lookups: 3, finished: 3, found: 2, done: true,
            byKind: ["weather": .init(lookups: 2, found: 2), "air_quality": .init(lookups: 1, found: 0)]
        )
    ]
    public var lookupProgressAsked = 0
}

extension FakeTerminatorServer {
    /// `GET /activities/{id}/conditions` and `POST /activities/conditions/lookup-missing`; nil
    /// for any other request.
    func routeConditions(method: String, parts: [String], state: inout State) throws -> (Int, Data?)? {
        switch (method, parts.count, parts.last) {
        case ("POST", 3, "lookup-missing") where parts[1] == "conditions":
            state.conditions.lookupsAsked += 1
            state.conditions.lookupPressed = true
            if let job = state.conditions.lookupJobID, state.jobs[job] == "queued" {
                return (202, try encoder.encode(ConditionsLookupQueued(jobID: job, alreadyQueued: true)))
            }
            let job = "conditions-\(state.conditions.lookupsAsked)"
            state.conditions.lookupJobID = job
            state.jobs[job] = "queued"
            return (202, try encoder.encode(ConditionsLookupQueued(jobID: job)))
        case ("GET", 3, "lookup-missing") where parts[1] == "conditions":
            return try lookupProgress(state: &state)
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

extension FakeTerminatorServer {
    /// Where the lookups have got to: the next scripted answer, `queueing` while the press's job
    /// waits (and then not done), as the server works it out.
    private func lookupProgress(state: inout State) throws -> (Int, Data?) {
        guard state.conditions.lookupPressed, let last = state.conditions.lookupProgress.last else {
            return (404, try encoder.encode(["detail": "No lookups asked for"]))
        }
        let answers = state.conditions.lookupProgress
        let turn = state.conditions.lookupProgressAsked
        state.conditions.lookupProgressAsked += 1
        var progress = turn < answers.count ? answers[turn] : last
        if let job = state.conditions.lookupJobID, ["queued", "started"].contains(state.jobs[job]) {
            progress.queueing = true
            progress.done = false
        }
        return (200, try encoder.encode(progress))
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
