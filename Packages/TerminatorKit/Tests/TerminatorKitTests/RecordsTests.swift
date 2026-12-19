import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// The server's answer as its docs' "Records" example has it (api.md, 0.78.0), with a real id in
/// place of its `"<uuid>"`.
@Suite("GET /activities/records") struct RecordsDecodingTests {
    static let answer = """
        {"distances": [{"name": "5K", "distance_m": 5000.0,
                        "efforts": [{"name": "5K", "distance_m": 5000.0, "elapsed_time_s": 1450,
                                     "moving_time_s": 1450, "pr_rank": 1,
                                     "activity_id": "6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b", "activity_name": "Tempo",
                                     "start_date": "2026-11-02T14:05:00Z", "sport_type": "Run",
                                     "attribution": "Garmin Forerunner 265"}]}],
         "runs_without_details": 12,
         "garmin_devices": ["Garmin Forerunner 265"],
         "years": [2026, 2025, 2023]}
        """

    @Test func theServersExampleReads() throws {
        let records = try JSONCoding.makeDecoder().decode(ActivityRecordsDTO.self, from: Data(Self.answer.utf8))
        let effort = try #require(records.distances.first?.efforts.first)
        #expect(records.distances.map(\.name) == ["5K"])
        #expect(records.distances.first?.distanceMeters == 5000)
        #expect(effort.elapsedTimeSeconds == 1450)
        #expect(effort.prRank == 1)
        #expect(effort.activityID == UUID(uuidString: "6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b"))
        #expect(effort.activityName == "Tempo")
        #expect(effort.attribution == "Garmin Forerunner 265")
        #expect(records.runsWithoutDetails == 12)
        #expect(records.garminDevices == ["Garmin Forerunner 265"])
        #expect(records.years == [2026, 2025, 2023])
    }

    /// A 0.77.0 server sends no `years`: Records then works its years out itself.
    @Test func anAnswerWithoutYearsReads() throws {
        // Under a key the app doesn't read, so the answer has no `years`.
        let text = Self.answer.replacingOccurrences(of: "\"years\"", with: "\"not_read\"")
        #expect(!text.contains("\"years\""))
        #expect(try JSONCoding.makeDecoder().decode(ActivityRecordsDTO.self, from: Data(text.utf8)).years == nil)
    }

    /// Nullable fields may come as null.
    @Test func whatTheServerMayLeaveOutReadsAsNil() throws {
        let text = Self.answer.replacingOccurrences(of: "\"pr_rank\": 1", with: "\"pr_rank\": null")
            .replacingOccurrences(of: "\"Tempo\"", with: "null")
            .replacingOccurrences(of: "\"attribution\": \"Garmin Forerunner 265\"", with: "\"attribution\": null")
        let effort = try #require(try JSONCoding.makeDecoder().decode(ActivityRecordsDTO.self, from: Data(text.utf8))
            .distances.first?.efforts.first)
        #expect(effort.prRank == nil && effort.activityName == nil && effort.attribution == nil)
    }

    /// A year as days without an offset, which the server reads in the account's time zone.
    @Test func aYearAsksFromItsFirstDayToTheNextYears() {
        #expect(API.activityRecords(.year(2026)).query == [
            URLQueryItem(name: "after", value: "2026-01-01"), URLQueryItem(name: "before", value: "2027-01-01")
        ])
        #expect(API.activityRecords(.allTime).query.isEmpty)
        #expect(API.activityRecords(.allTime).path == "activities/records")
    }

    @Test func runsWithoutDetailsAreAskedForAsTheServersDocsSay() {
        let query = API.runsWithoutDetails(limit: 20, cursor: "abc").query
        #expect(query.contains(URLQueryItem(name: "details", value: "false")))
        #expect(query.filter { $0.name == "sport_type" }.compactMap(\.value) == ["Run", "TrailRun", "VirtualRun"])
        #expect(query.contains(URLQueryItem(name: "cursor", value: "abc")))
        #expect(!query.contains { $0.name == "after" || $0.name == "before" })
        // A year's list asks for that year's runs, as its records' count does.
        let year = API.runsWithoutDetails(.year(2026)).query
        #expect(year.contains(URLQueryItem(name: "after", value: "2026-01-01")))
        #expect(year.contains(URLQueryItem(name: "before", value: "2027-01-01")))
    }

    @Test func thePeriodsOfferedAreAllTimeThenEachYearNewestFirst() {
        #expect(RecordsPeriod.offered(newest: 2026, oldest: 2024) == [.allTime, .year(2026), .year(2025), .year(2024)])
        #expect(RecordsPeriod.offered(newest: 2026, oldest: 2030) == [.allTime, .year(2026)])
        #expect(RecordsPeriod.year(2026).key == "2026" && RecordsPeriod.allTime.key == "all")
        // The server's years, gaps and all.
        #expect(RecordsPeriod.offered(years: [2026, 2023]) == [.allTime, .year(2026), .year(2023)])
    }
}

/// The fake server's records, as the server's 0.77.0 ranks them: what the app's tests rely on.
@Suite("The fake server's records") struct FakeRecordsTests {
    let server = FakeTerminatorServer()
    let api: APIClient

    init() {
        api = APIClient(transport: server, credentials: InMemoryCredentialStore())
    }

    func logIn() async throws {
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
    }

    /// A run of `meters` in `seconds`, its full details fetched unless `details` is false.
    static func run(_ name: String, on day: String, meters: Double = 5000, seconds: Int, sport: String = "Run", details: Bool = true)
        -> ActivityDTO {
        var run = ActivityDTO.sample(
            name: name, sport: sport, start: DayKey(rawValue: day)!.date()!.addingTimeInterval(8 * 3600), meters: meters, seconds: seconds
        )
        if details { FakeTerminatorServer.fillDetails(&run, fetchedAt: .now) }
        return run
    }

    @Test func theFastestThreeAtEachDistanceFastestFirstAndATieToTheEarlierRun() async throws {
        try await logIn()
        let runs = [
            Self.run("Easy", on: "2026-03-01", seconds: 1800), Self.run("Tempo", on: "2026-04-01", seconds: 1500),
            Self.run("Race", on: "2026-05-01", seconds: 1300), Self.run("Again", on: "2026-06-01", seconds: 1500),
            Self.run("Ride", on: "2026-06-02", seconds: 600, sport: "Ride")
        ]
        server.withState { $0.activities = runs }
        let records = try await api.send(API.activityRecords(.allTime))
        let fiveK = try #require(records.distances.first { $0.name == "5K" })
        #expect(fiveK.efforts.map(\.activityName) == ["Race", "Tempo", "Again"])  // Tempo before Again: earlier
        #expect(records.distances.map(\.distanceMeters) == records.distances.map(\.distanceMeters).sorted())
        #expect(!records.distances.flatMap(\.efforts).contains { $0.activityName == "Ride" })  // runs only
        #expect(records.runsWithoutDetails == 0)
    }

    @Test func aYearHasOnlyItsRunsAndCountsTheRunsWithoutDetails() async throws {
        try await logIn()
        server.withState {
            $0.activities = [
                Self.run("Last year", on: "2025-12-31", seconds: 1200), Self.run("This year", on: "2026-01-01", seconds: 1400),
                Self.run("Not fetched", on: "2026-02-01", seconds: 1000, details: false),
                Self.run("Old, not fetched", on: "2025-02-01", seconds: 1000, details: false)
            ]
        }
        let records = try await api.send(API.activityRecords(.year(2026)))
        #expect(Set(records.distances.flatMap(\.efforts).compactMap(\.activityName)) == ["This year"])
        #expect(records.years == [2026, 2025])  // whatever the period: runs with best efforts only
        #expect(records.runsWithoutDetails == 1)
        // The year's list matches the year's count; all time's has both.
        let year = try await api.send(API.runsWithoutDetails(.year(2026)))
        #expect(year.items.compactMap(\.name) == ["Not fetched"])
        #expect(year.total == records.runsWithoutDetails)
        let page = try await api.send(API.runsWithoutDetails())
        #expect(page.items.compactMap(\.name).sorted() == ["Not fetched", "Old, not fetched"])
        #expect(page.total == 2)
    }

    @Test func garminsAreNamed() async throws {
        try await logIn()
        var run = Self.run("Watch", on: "2026-03-01", seconds: 1500)
        run.attribution = "Garmin Forerunner 265"
        server.withState { $0.activities = [run, Self.run("Phone", on: "2026-03-02", seconds: 1600)] }
        let records = try await api.send(API.activityRecords(.allTime))
        #expect(records.garminDevices == ["Garmin Forerunner 265"])
        #expect(records.distances.first?.efforts.first?.attribution == "Garmin Forerunner 265")
    }
}

extension StoreSuites {
    /// Records' last answer for each period, kept so Records shows offline (SchemaV13, 0.33.0).
    @Suite("Records kept for offline", .serialized)
    struct RecordsStoreTests {
        let container: ModelContainer

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
        }

        func kept() throws -> [String: ActivityRecordsDTO] {
            let rows = try ModelContext(container).fetch(FetchDescriptor<CachedRecords>())
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.period, $0.records ?? ActivityRecordsDTO(distances: [])) })
        }

        static func records(missing: Int) -> ActivityRecordsDTO {
            ActivityRecordsDTO(distances: [
                .init(name: "5K", distanceMeters: 5000, efforts: [.init(elapsedTimeSeconds: 1450, activityID: UUID(), startDate: .now)])
            ], runsWithoutDetails: missing)
        }

        @Test func eachAnswerReplacesItsPeriodsLastAndLeavesTheOthers() async throws {
            let store = await SyncStore.make(container: container)
            try await store.applyRecords(Self.records(missing: 1), period: .allTime)
            try await store.applyRecords(Self.records(missing: 2), period: .year(2026))
            try await store.applyRecords(Self.records(missing: 3), period: .allTime)
            let kept = try kept()
            #expect(kept.count == 2)
            #expect(kept["all"]?.runsWithoutDetails == 3)
            #expect(kept["2026"]?.runsWithoutDetails == 2)
        }

        @Test func loggingOutForgetsThem() async throws {
            let store = await SyncStore.make(container: container)
            try await store.applyRecords(Self.records(missing: 1), period: .allTime)
            try await store.wipe()
            #expect(try kept().isEmpty)
        }

        /// What a read finishing after a log out drops again: its period only.
        @Test func forgettingAPeriodLeavesTheOthers() async throws {
            let store = await SyncStore.make(container: container)
            try await store.applyRecords(Self.records(missing: 1), period: .allTime)
            try await store.applyRecords(Self.records(missing: 2), period: .year(2026))
            try await store.forgetRecords(.year(2026))
            #expect(try kept().keys.sorted() == ["all"])
        }

        /// A 0.32.0 store (SchemaV12) on disk, with a change queued, opens as SchemaV13 with no
        /// records yet, and keeps the change.
        @Test func aVersion12StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV12.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
            #expect(try migrated.fetch(FetchDescriptor<CachedRecords>()).isEmpty)
        }
    }
}
