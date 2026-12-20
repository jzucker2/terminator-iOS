import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// An activity's weather and air quality from each source (`GET /activities/{id}/conditions`,
/// the server's 0.84.0), "Look up missing", and which sources the server offers.
@Suite("Weather and air quality")
struct ConditionsTests {
    /// The server's answer, as terminator-iOS#67 has it from the server (made-up values in the
    /// shape it sends): NWS's and Open-Meteo's weather, AirNow's past day and Open-Meteo's hour.
    static let answer = """
        {"weather": {"provider": "nws", "source": "National Weather Service", "station_id": "KCQT",
                     "station_name": "Los Angeles / USC Campus Downtown", "observed_at": "2026-12-18T08:00:00Z",
                     "description": "Clear", "temperature_c": 8.3, "dewpoint_c": 3.1, "relative_humidity_pct": 70.0,
                     "wind_speed_mps": 1.1, "wind_gust_mps": null, "wind_direction_deg": 0.0},
         "air_quality": null,
         "weather_sources": [
           {"provider": "nws", "source": "National Weather Service",
            "station_id": "KCQT", "station_name": "Los Angeles / USC Campus Downtown",
            "observed_at": "2026-12-18T08:00:00Z", "description": "Clear",
            "temperature_c": 8.3, "dewpoint_c": 3.1, "relative_humidity_pct": 70.0,
            "wind_speed_mps": 1.1, "wind_gust_mps": null, "wind_direction_deg": 0.0},
           {"provider": "open_meteo", "source": "Open-Meteo.com (CC BY 4.0), modelled",
            "station_id": null, "station_name": null,
            "observed_at": "2026-12-18T08:00:00Z", "description": "Clear",
            "temperature_c": 8.2, "dewpoint_c": 3.2, "relative_humidity_pct": 71.0,
            "wind_speed_mps": 1.2, "wind_gust_mps": 2.5, "wind_direction_deg": 5.0}],
         "air_quality_sources": [
           {"provider": "airnow", "source": "AirNow (preliminary data)",
            "date_observed": "2026-12-18", "hour_observed": null, "local_time_zone": null,
            "aqi": 40, "category": "Good", "category_number": 1, "pollutant": "O3",
            "reporting_area": "Los Angeles - N. Main Street", "state_code": "CA"},
           {"provider": "open_meteo",
            "source": "Open-Meteo.com (CC BY 4.0), CAMS ENSEMBLE model data",
            "date_observed": "2026-12-18", "hour_observed": 0, "local_time_zone": "GMT-8",
            "aqi": 67, "category": "Moderate", "category_number": 2, "pollutant": "PM2.5",
            "reporting_area": null, "state_code": null}]}
        """

    @Test func readsEverySourcesAnswer() throws {
        let conditions = try JSONCoding.makeDecoder().decode(ActivityConditions.self, from: Data(Self.answer.utf8))
        #expect(conditions.weatherSources.map(\.provider) == [ConditionsProvider.nws, ConditionsProvider.openMeteo])
        let nws = try #require(conditions.weatherSources.first)
        #expect(nws.stationID == "KCQT" && nws.description == "Clear")
        #expect(nws.observedAt == ServerDate.parse("2026-12-18T08:00:00Z"))
        #expect(nws.temperatureC == 8.3 && nws.windGustMps == nil && nws.windDirectionDeg == 0)
        let model = conditions.weatherSources[1]
        #expect(model.stationID == nil && model.stationName == nil && model.windGustMps == 2.5)

        #expect(conditions.airQualitySources.map(\.provider) == [ConditionsProvider.airNow, ConditionsProvider.openMeteo])
        let airNow = conditions.airQualitySources[0]
        #expect(airNow.hourObserved == nil && airNow.localTimeZone == nil)  // a past day's reading
        #expect(airNow.aqi == 40 && airNow.categoryNumber == 1 && airNow.pollutant == "O3" && airNow.stateCode == "CA")
        let modelled = conditions.airQualitySources[1]
        #expect(modelled.hourObserved == 0 && modelled.localTimeZone == "GMT-8" && modelled.reportingArea == nil)
        #expect(modelled.dateObserved == "2026-12-18")
        #expect(!conditions.isEmpty)
    }

    @Test func nothingFoundIsEmpty() throws {
        let json = #"{"weather": null, "air_quality": null, "weather_sources": [], "air_quality_sources": []}"#
        #expect(try JSONCoding.makeDecoder().decode(ActivityConditions.self, from: Data(json.utf8)).isEmpty)
    }

    @Test func aCachedAnswerReadsBackAsItWas() throws {
        let conditions = try JSONCoding.makeDecoder().decode(ActivityConditions.self, from: Data(Self.answer.utf8))
        let data = try JSONCoding.makeEncoder().encode(conditions)
        #expect(try JSONCoding.makeDecoder().decode(ActivityConditions.self, from: data) == conditions)
    }

    @Test func theEndpointsAreTheServers() {
        let id = UUID()
        #expect(API.activityConditions(id).path == "activities/\(id.uuidString.lowercased())/conditions")
        #expect(API.activityConditions(id).method == .get)
        #expect(API.lookUpMissingConditions().path == "activities/conditions/lookup-missing")
        #expect(API.lookUpMissingConditions().method == .post)
    }

    @Test func eachSwitchIsASettingOfItsOwn() {
        #expect(PreferencesUpdate.lookUp(.weather, on: true).fieldNames == "look_up_weather")
        #expect(PreferencesUpdate.lookUp(.airQuality, on: false).fieldNames == "look_up_air_quality")
        #expect(PreferencesUpdate.lookUp(.openMeteo, on: true).fieldNames == "look_up_open_meteo")
        let key = OutboxOperation.updatePreferences(.lookUp(.openMeteo, on: true)).entityKey
        #expect(PreferenceGroup.conditions.waits(amongKeys: [key]))
        #expect(!PreferenceGroup.notifications.waits(amongKeys: [key]))
    }

    /// As the web app shows them: the user's units, the wind from where it comes, the AQI with
    /// its words, and each source's credit.
    @Test func eachSourceReadsAsTheWebAppShowsIt() throws {
        let conditions = try JSONCoding.makeDecoder().decode(ActivityConditions.self, from: Data(Self.answer.utf8))
        let nws = conditions.weatherSources[0], model = conditions.weatherSources[1]
        #expect(ConditionsFormat.rows(nws, units: .metric).map(\.value) == ["Clear", "8 °C", "70%", "3 °C", "4 km/h N"])
        #expect(ConditionsFormat.rows(model, units: .imperial).map(\.label) == ["Weather", "Temperature", "Humidity", "Dew point", "Wind"])
        #expect(ConditionsFormat.rows(model, units: .imperial).last?.value == "3 mph N, gusts 6 mph")
        #expect(ConditionsFormat.rows(WeatherReading(provider: "nws", source: "", observedAt: .now), units: .metric).isEmpty)
        #expect(ConditionsFormat.heading(nws) == "Observed (National Weather Service)")
        #expect(ConditionsFormat.heading(model) == "Modelled (Open-Meteo)")

        #expect(ConditionsFormat.wind(metersPerSecond: 3.9, fromDegrees: 315, units: .metric) == "14 km/h NW")
        #expect(ConditionsFormat.wind(metersPerSecond: 4, fromDegrees: 350, units: .imperial) == "9 mph N")
        #expect(ConditionsFormat.wind(metersPerSecond: 0, fromDegrees: 90, units: .metric) == "0 km/h")  // calm: from nowhere

        let airNow = conditions.airQualitySources[0]
        #expect(ConditionsFormat.value(airNow) == "AQI 40 Good (O3)")
        #expect(ConditionsFormat.label(airNow, among: 2) == "Air quality (AirNow)")
        #expect(ConditionsFormat.label(airNow, among: 1) == "Air quality")
        #expect(ConditionsFormat.color(category: 1)?.green == 228.0 / 255)
        #expect(ConditionsFormat.color(category: 6) != nil && ConditionsFormat.color(category: 7) == nil)

        let credits = ConditionsFormat.credits(conditions) { _ in "8:00" }.map { String($0.characters) }
        #expect(credits == [
            "Weather: National Weather Service, station KCQT (Los Angeles / USC Campus Downtown), observed 8:00.",
            "Weather: Open-Meteo.com (CC BY 4.0), modelled for 8:00.",
            "Air quality: AirNow, Los Angeles - N. Main Street, CA, the day's reading for 2026-12-18 (preliminary data).",
            "Air quality: Open-Meteo.com (CC BY 4.0), from CAMS ENSEMBLE model data, 2026-12-18 00:00 GMT-8."
        ])
        // Open-Meteo's licence asks for a link to it, and CAMS's for its data.
        let links = ConditionsFormat.credits(conditions) { _ in "" }.flatMap { $0.runs.compactMap(\.link) }
        #expect(links == [ConditionsFormat.openMeteoURL, ConditionsFormat.openMeteoURL, ConditionsFormat.camsURL].compactMap { $0 })
    }

    @Test func theFakeServerAnswersAsTheServer() async throws {
        let server = FakeTerminatorServer()
        let api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        let activities = server.withState { $0.activities }
        let first = try await api.send(API.activityConditions(activities[0].id))
        #expect(first.weatherSources.count == 2 && first.airQualitySources.count == 2)
        #expect(try await api.send(API.activityConditions(activities[1].id)).isEmpty)  // none looked up
        await #expect(throws: APIError.http(status: 404, detail: "Activity not found")) {
            try await api.send(API.activityConditions(UUID()))
        }

        // One job at a time: asked again while it waits, the same one.
        let queued = try await api.send(API.lookUpMissingConditions())
        #expect(!queued.alreadyQueued && queued.status == "queued")
        let again = try await api.send(API.lookUpMissingConditions())
        #expect(again.alreadyQueued && again.jobID == queued.jobID)
        server.withState { $0.jobs[queued.jobID] = "finished" }
        #expect(try await api.send(API.lookUpMissingConditions()).jobID != queued.jobID)

        let config = try await api.send(API.clientConfig())
        #expect(config.conditions == server.withState { $0.conditions.offered })
        #expect(ConditionsChoice.allCases.allSatisfy { $0.source(in: config.conditions).on })
    }
}

extension StoreSuites {
    /// Each activity's last answer in the cache, and the three switches in the outbox (0.40.0).
    @Suite("Weather and air quality in the cache", .serialized)
    struct ConditionsStoreTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            return SyncEngine(api: api, store: await SyncStore.make(container: container))
        }

        func activity(_ id: UUID) throws -> CachedActivity? {
            try ModelContext(container).fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == id })).first
        }

        func profile() throws -> CachedProfile {
            try #require(try ModelContext(container).fetch(FetchDescriptor<CachedProfile>()).first)
        }

        @Test func anAnswerIsKeptOnItsActivityAndAPullKeepsIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            #expect(try activity(id)?.conditions == nil)
            let answer = try await api.send(API.activityConditions(id))
            try await engine.store.applyConditions(answer, to: id)
            #expect(try activity(id)?.conditions == answer)
            // A pull doesn't send them: what's kept stays.
            #expect(await engine.sync(.everything).outcome == .succeeded)
            #expect(try activity(id)?.conditions == answer)
            // A later answer replaces it.
            try await engine.store.applyConditions(ActivityConditions(), to: id)
            #expect(try activity(id)?.conditions?.isEmpty == true)
        }

        @Test func anAnswerForAnActivityNotCachedIsDropped() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = UUID()
            try await engine.store.applyConditions(FakeTerminatorServer.sampleConditions(at: .now), to: id)
            #expect(try activity(id) == nil)
        }

        @Test func aSwitchChangedOfflineShowsAtOnceAndIsSentLater() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            #expect(try profile().lookUpOpenMeteo == true)  // the sample's
            server.isOffline = true
            try await engine.changePreferences(.lookUp(.openMeteo, on: false))
            #expect(try profile().lookUpOpenMeteo == false)
            #expect(try profile().looksUp(.openMeteo) == false)
            #expect(try profile().syncState == .pendingUpdate)
            server.isOffline = false
            #expect(await engine.sync().outcome == .succeeded)
            #expect(server.withState { $0.user.lookUpOpenMeteo } == false)
            #expect(try profile().serverPreferences?.lookUpOpenMeteo == false)
            #expect(try profile().syncState == .synced)
        }

        @Test func aRefusedSwitchGoesBack() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["PATCH users/me/preferences"] = 422 }
            try await engine.changePreferences(.lookUp(.weather, on: false))
            await engine.sync()
            #expect(try profile().lookUpWeather == true)  // the server's again
            #expect(try profile().syncState == .synced)
            let issues = try ModelContext(container).fetch(FetchDescriptor<SyncIssue>())
            #expect(issues.count == 1)
        }

        /// A 0.39.0 store (SchemaV13) on disk, with an activity, a profile and a change queued,
        /// opens as SchemaV14 with no conditions or switches yet, and keeps the rest.
        @Test func aVersion13StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV13.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let run = SchemaV13.CachedActivity(remoteID: id, stravaID: 42, displayName: "Morning Run")
                run.detailsData = Data("{}".utf8)
                context.insert(run)
                context.insert(SchemaV13.CachedProfile(userID: UUID(), email: "ada@example.com", units: "imperial"))
                context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            let run = try #require(try migrated.fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(run.remoteID == id && run.displayName == "Morning Run" && run.detailsData == Data("{}".utf8))
            #expect(run.conditions == nil)
            let profile = try #require(try migrated.fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(profile.units == "imperial" && profile.lookUpWeather == nil && profile.looksUp(.openMeteo) == nil)
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
        }
    }
}
