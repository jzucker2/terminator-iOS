import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// What Home keeps from `GET /home`: the Strava account's freshness and the rotation.
    @Suite("Home's extras from the server", .serialized)
    struct HomeSyncTests {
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

        func home() throws -> [CachedHome] {
            try ModelContext(container).fetch(FetchDescriptor<CachedHome>())
        }

        @Test func aPullKeepsTheStravaAccountAndTheRotation() async throws {
            let engine = try await makeEngine()
            #expect(await engine.sync().outcome == .succeeded)
            let sent = server.withState { $0.home }
            let kept = try #require(try home().first)
            #expect(try home().count == 1)
            #expect(kept.stravaLinked)
            #expect(kept.stravaWebhook)
            // The later of the two (to the second: the answer's dates are text).
            let heard = try #require(kept.stravaLastHeardFrom)
            let event = try #require(sent.strava?.lastEventAt)
            #expect(abs(heard.timeIntervalSince(event)) < 1)
            #expect(kept.rotation == sent.rotation)
            #expect(server.requests.contains("GET home"))
        }

        @Test func itsAskedForInThePhonesTimeZone() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            // So the rotation's today is the phone's, not the server's.
            #expect(server.withState { $0.homeTimeZones } == [nil, TimeZone.current.identifier])
        }

        @Test func aTimeZoneTheServerDoesntKnowIsAskedAgainWithoutOne() async throws {
            let engine = try await makeEngine()
            server.withState { $0.unknownTimeZones = [TimeZone.current.identifier] }
            #expect(await engine.sync().outcome == .succeeded)
            #expect(server.withState { $0.homeTimeZones } == [nil, TimeZone.current.identifier, nil])
            #expect(try home().first?.rotation != nil)  // still shown, in the server's days
        }

        @Test func eachPullReplacesTheLast() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.home.strava = nil; $0.home.rotation = nil }
            await engine.sync()
            let kept = try #require(try home().first)
            #expect(try home().count == 1)
            #expect(!kept.stravaLinked)
            #expect(kept.stravaLastHeardFrom == nil)
            #expect(kept.rotation == nil)
        }

        @Test func loggingOutForgetsIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            try await engine.store.wipe()
            #expect(try home().isEmpty)
        }

        @Test func aVersion5StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV5.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try SchemaV7.PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
            #expect(try migrated.fetch(FetchDescriptor<CachedHome>()).isEmpty)
        }
    }
}

/// The server's answer as it sends it: every field of its `HomeSummary`, of which the app reads
/// two. Unknown keys are ignored, so the server can add fields.
@Suite("GET /home's answer") struct HomeDecodingTests {
    static let answer = """
        {
          "timezone": "America/New_York", "today": "2026-12-16",
          "week_start": "2026-12-14", "week_end": "2026-12-20",
          "steps": {"day": "2026-12-16", "steps": 8123, "goal": 10000, "week": 21000},
          "total": {"count": 2, "distance_m": 12000.0, "moving_time_s": 3600, "elevation_gain_m": 40.0},
          "by_sport": [], "garmin_devices": ["Garmin Forerunner 265"], "activities": [], "needs_doing": [],
          "strava": {
            "athlete_id": 12345, "firstname": "Ada", "lastname": null, "scope": "read,activity:read_all",
            "last_synced_at": "2026-12-16T08:00:00.123456Z", "last_event_at": "2026-12-16T09:30:00.654321Z",
            "webhook": true
          },
          "current_injuries": [],
          "rotation": {
            "days": [["Leg day"], ["Upper body", "Core"]], "paused": ["Core"],
            "yesterday": {
              "date": "2026-12-15", "rotation_day": 1, "workouts": ["Leg day"], "done": ["Leg day"],
              "remaining": [], "activities": [], "garmin_devices": ["Garmin Forerunner 265"]
            },
            "today": {
              "date": "2026-12-16", "rotation_day": 2, "workouts": ["Upper body", "Core"], "done": [],
              "remaining": ["Upper body", "Core"], "activities": [], "garmin_devices": []
            },
            "tomorrow": {
              "date": "2026-12-17", "rotation_day": 1, "workouts": ["Leg day"], "done": [],
              "remaining": ["Leg day"], "activities": [], "garmin_devices": []
            }
          }
        }
        """

    @Test func theAppReadsTheStravaAccountAndTheRotation() throws {
        let home = try JSONCoding.makeDecoder().decode(HomeDTO.self, from: Data(Self.answer.utf8))
        let strava = try #require(home.strava)
        #expect(strava.webhook)
        #expect(strava.lastHeardFrom == strava.lastEventAt)
        #expect(strava.lastEventAt == ServerDate.parse("2026-12-16T09:30:00.654321Z"))
        let rotation = try #require(home.rotation)
        #expect(rotation.days.map(\.date.rawValue) == ["2026-12-15", "2026-12-16", "2026-12-17"])
        #expect(rotation.yesterday.done == ["Leg day"])
        #expect(rotation.yesterday.garminDevices == ["Garmin Forerunner 265"])
        #expect(rotation.today.rotationDay == 2)
        #expect(rotation.paused == ["Core"])
    }

    @Test func noStravaAndNoRotationAreNull() throws {
        let answer = #"{"timezone": "UTC", "strava": null, "rotation": null}"#
        let home = try JSONCoding.makeDecoder().decode(HomeDTO.self, from: Data(answer.utf8))
        #expect(home.strava == nil)
        #expect(home.rotation == nil)
        #expect(home.timeZone == "UTC")
    }

    @Test func homeAskedWithoutAZoneSaysTheAccountsOrTheServers() async throws {
        let server = FakeTerminatorServer()
        server.withState { $0.serverTimeZone = "Europe/Berlin" }
        let api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        // What About shows; the sync's always asks with the phone's, and gets that back.
        #expect(try await api.send(API.home(timeZone: nil)).timeZone == "Europe/Berlin")
        #expect(try await api.send(API.home(timeZone: "America/New_York")).timeZone == "America/New_York")
        // An account with a time zone of its own (the server's 0.69.0): that one, unless asked.
        _ = try await api.send(API.updatePreferences(.timeZone("Asia/Tokyo")))
        #expect(try await api.send(API.home(timeZone: nil)).timeZone == "Asia/Tokyo")
        #expect(try await api.send(API.home(timeZone: "America/New_York")).timeZone == "America/New_York")
    }
}
