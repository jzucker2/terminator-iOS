import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// An activity's conditions summary (`conditions_summary`, the server's 0.87.0), and what a row
/// shows of it (0.42.0).
struct ConditionsSummaryTests {
    /// The server's example, from its pull request and the app's issue, as it is.
    @Test func decodesTheServersExample() throws {
        let json = """
        {"id": "6f1b3c1e-8a5e-4b8e-9f7a-1c2d3e4f5a6b", "strava_id": 1, "missing": [],
         "conditions_summary": {"temperature_c": 8.3, "description": "Clear", "weather_provider": "nws",
          "weather_source": "National Weather Service", "aqi": 57, "aqi_category_number": 2,
          "air_quality_provider": "airnow", "air_quality_source": "AirNow (preliminary data)"}}
        """
        let dto = try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(json.utf8))
        #expect(dto.conditionsSummary == ConditionsSummaryDTO(
            temperatureC: 8.3, description: "Clear", weatherProvider: "nws", weatherSource: "National Weather Service",
            aqi: 57, aqiCategoryNumber: 2, airQualityProvider: "airnow", airQualitySource: "AirNow (preliminary data)"
        ))
    }

    /// `null` (nothing found) and a half that's all `null` decode, as the server sends them.
    @Test func decodesNullAndAHalf() throws {
        let none = #"{"id": "6f1b3c1e-8a5e-4b8e-9f7a-1c2d3e4f5a6b", "strava_id": 1, "missing": [], "conditions_summary": null}"#
        #expect(try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(none.utf8)).conditionsSummary == nil)
        let half = """
        {"temperature_c": null, "description": null, "weather_provider": null, "weather_source": null,
         "aqi": 40, "aqi_category_number": 1, "air_quality_provider": "airnow", "air_quality_source": "AirNow (preliminary data)"}
        """
        let summary = try JSONCoding.makeDecoder().decode(ConditionsSummaryDTO.self, from: Data(half.utf8))
        #expect(ConditionsFormat.weather(summary, units: .metric) == nil)
        #expect(ConditionsFormat.airQuality(summary) == "AQI 40 Good")
        #expect(ConditionsFormat.credit(summary) == "AirNow (preliminary data)")
    }

    /// As the server picks: the first weather and the first air quality, observations first.
    @Test func takesTheFirstOfEachAsTheServerDoes() throws {
        let conditions = FakeTerminatorServer.sampleConditions(at: Date(timeIntervalSince1970: 1_800_000_000))
        let summary = try #require(ConditionsSummaryDTO.of(conditions))
        #expect(summary.weatherProvider == ConditionsProvider.nws && summary.temperatureC == 8.3)
        #expect(summary.airQualityProvider == ConditionsProvider.airNow && summary.aqi == 40)
        #expect(ConditionsSummaryDTO.of(ActivityConditions()) == nil)
    }

    /// The row's words: the temperature in the user's units, the category named, and each
    /// source's credit once, in the server's words.
    @Test func aRowShowsTheFiguresAndTheirCredit() {
        let openMeteo = "Open-Meteo.com (CC BY 4.0), modelled"
        let summary = ConditionsSummaryDTO(
            temperatureC: 20, description: "Partly Cloudy", weatherProvider: "open_meteo", weatherSource: openMeteo,
            aqi: 120, aqiCategoryNumber: 3, airQualityProvider: "airnow", airQualitySource: "AirNow (preliminary data)"
        )
        #expect(ConditionsFormat.weather(summary, units: .metric) == "20 °C Partly Cloudy")
        #expect(ConditionsFormat.weather(summary, units: .imperial) == "68 °F Partly Cloudy")
        #expect(ConditionsFormat.airQuality(summary) == "AQI 120 Unhealthy for Sensitive Groups")
        #expect(ConditionsFormat.credit(summary) == "\(openMeteo) · AirNow (preliminary data)")
        var same = summary
        same.airQualitySource = openMeteo
        #expect(ConditionsFormat.credit(same) == openMeteo)
        #expect(ConditionsFormat.credit(ConditionsSummaryDTO(weatherSource: openMeteo)) == nil)  // no figures, no credit
    }

    /// A cursor from before 0.42.0 belongs to a cache whose activities have no summary, so it's
    /// dropped and the next pull is a full one.
    @Test func aCursorFromBefore0420IsDropped() throws {
        let suite = "ConditionsSummaryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try #require(URL(string: "https://terminator.example.com"))
        let user = UUID()
        defaults.set(["\(server.absoluteString) \(user.uuidString.lowercased())": "old"], forKey: "changesCursors.v5")
        let cursors = ChangesCursors(defaults: defaults)
        #expect(cursors.cursor(server: server, user: user) == nil)
        #expect(defaults.object(forKey: "changesCursors.v5") == nil)
    }
}

extension StoreSuites {
    /// The summary in the cache (SchemaV16, 0.42.0).
    @Suite("Conditions summaries in the cache", .serialized)
    struct ConditionsSummaryStoreTests {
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

        /// A pull keeps each activity's summary, and a new one from the server (its readings
        /// looked up again) replaces it.
        @Test func aPullKeepsTheSummaryAndItsChanges() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            #expect(try activity(id)?.conditionsSummary?.aqi == 40)
            server.withState { $0.activities[0].conditionsSummary?.aqi = 52 }
            #expect(await engine.sync(.everything).outcome == .succeeded)
            #expect(try activity(id)?.conditionsSummary?.aqi == 52)
            server.withState { $0.activities[0].conditionsSummary = nil }
            #expect(await engine.sync(.everything).outcome == .succeeded)
            #expect(try activity(id)?.conditionsSummary == nil)
        }

        /// A 0.41.0 store (SchemaV15) on disk, with an activity and a change queued, opens as
        /// SchemaV16 with no summary yet, and keeps the rest.
        @Test func aVersion15StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV15.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let run = SchemaV15.CachedActivity(remoteID: id, stravaID: 42, displayName: "Morning Run")
                run.summaryPolyline = FakeTerminatorServer.sampleRoute
                context.insert(run)
                context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            let run = try #require(try migrated.fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(run.remoteID == id && run.summaryPolyline == FakeTerminatorServer.sampleRoute)
            #expect(run.conditionsSummaryData == nil)
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
        }
    }
}
