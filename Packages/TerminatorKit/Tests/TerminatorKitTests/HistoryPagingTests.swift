import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// What's older than a pull brings, paged as the server's 0.73.0 pages it: activities by
    /// `next_cursor` past the newest the pull keeps, and a chart's whole history for "All"
    /// (measurements by their `Link` header, days by `until`), all kept in the cache.
    @Suite("Paging back past the cache", .serialized)
    struct HistoryPagingTests {
        let server: FakeTerminatorServer
        let credentials = InMemoryCredentialStore()
        let container: ModelContainer
        let api: APIClient
        let cursors = ChangesCursors.inMemory()
        static let day: TimeInterval = 86400

        init() throws {
            // Seven activities a day apart, the newest today; no measurements or days but those set.
            var state = FakeTerminatorServer.sampleState()
            state.activities = (0..<7).map {
                ActivityDTO.sample(name: "Run \($0)", sport: "Run", start: .now - Self.day * Double($0), meters: 5000, seconds: 1500)
            }
            server = FakeTerminatorServer(state: state)
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: credentials)
        }

        /// Pulls the newest 4, two to a page; a chart's history three to a page.
        func makeEngine() async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            var limits = SyncEngine.Limits()
            limits.activities = 4
            limits.activityPageSize = 2
            limits.historyPageSize = 3
            return SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits, cursors: cursors)
        }

        func cachedNames() throws -> [String] {
            try ModelContext(container)
                .fetch(FetchDescriptor<CachedActivity>(sortBy: [SortDescriptor(\.startDate, order: .reverse)]))
                .map(\.displayName)
        }

        func requests(_ line: String) -> Int {
            server.requests.filter { $0 == line }.count
        }

        @Test func aPullPagesByCursorAndTheListGoesOnFromWhereItEnded() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 3"])
            #expect(requests("GET activities") == 2)
            #expect(await engine.olderActivitiesRemain() == true)

            #expect(try await engine.loadOlderActivities())
            #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 3", "Run 4", "Run 5"])
            #expect(requests("GET activities") == 3)  // one page, from where the pull ended
            #expect(try await !engine.loadOlderActivities())
            #expect(try cachedNames().count == 7)
            #expect(await engine.olderActivitiesRemain() == false)
            #expect(try await !engine.loadOlderActivities())
            #expect(requests("GET activities") == 4)  // nothing left: not asked again

            // Pulling everything again brings the newest 4, and keeps the older ones read; the
            // list goes on from the pull's end again, in case older ones came meanwhile.
            await engine.sync(.everything)
            #expect(try cachedNames().count == 7)
            #expect(await engine.olderActivitiesRemain() == true)
        }

        /// A full Strava sync can bring activities older than every one the list has read. The
        /// server then answers `reset`, and the list goes on past what it has, to them.
        @Test func olderOnesBroughtAfterTheListReachedTheEndAreReadToo() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            while try await engine.loadOlderActivities() {}
            #expect(await engine.olderActivitiesRemain() == false)
            server.withState {
                $0.activities.append(ActivityDTO.sample(name: "Imported", sport: "Run", start: .now - Self.day * 30, meters: 1, seconds: 1))
            }
            await engine.sync(.everything)
            while try await engine.loadOlderActivities() {}
            #expect(try cachedNames() == (0..<7).map { "Run \($0)" } + ["Imported"])
        }

        /// Activities sharing a start time can be split between pages: one cached from the next
        /// page (or the one before) isn't taken for deleted. Nor is an older one a pull didn't
        /// reach that shares the pull's oldest time.
        @Test func activitiesSharingAStartTimeAreNeverTakenForDeleted() async throws {
            let store = await SyncStore.make(container: container)
            let all = server.withState { $0.activities }
            var twin = all[3]
            twin.id = UUID()
            twin.name = "Twin"
            try await store.applyActivities(all + [twin], complete: true)
            let cached = try await store.cachedActivityIDs()
            // A page ending at Run 3, its twin on the next; and one starting at it.
            try await store.applyOlderActivities([all[2], all[3]], last: false, cached: cached)
            try await store.applyOlderActivities([all[3], all[4]], last: false, cached: cached)
            #expect(try cachedNames().contains("Twin"))
            // A pull of the newest 4, whose oldest is Run 3: the twin is on its next page.
            try await store.applyActivities(Array(all.prefix(4)), complete: false)
            #expect(try cachedNames().count == 8)
        }

        /// What a sync stores while a page or a chart's history is being read isn't the read's to
        /// drop: only rows cached before it asked are checked.
        @Test func aReadNeverDropsWhatASyncStoredMeanwhile() async throws {
            let store = await SyncStore.make(container: container)
            let all = server.withState { $0.activities }
            try await store.applyActivities([all[0], all[2], all[4]], complete: true)
            let cached = try await store.cachedActivityIDs()
            try await store.applyChanges(ChangesDTO(cursor: "c", activities: [all[3]]))  // a sync, meanwhile
            try await store.applyOlderActivities([all[2], all[4]], last: false, cached: cached)
            #expect(try cachedNames() == ["Run 0", "Run 2", "Run 3", "Run 4"])

            let weight = MeasurementDTO(
                id: UUID(), kind: "weight", value: 70, unit: "kg", measuredAt: .now - Self.day,
                source: "health", sourceName: "Scale", sampleID: UUID().uuidString
            )
            let before = try await store.cachedMeasurementIDs(kind: "weight")
            try await store.applyChanges(ChangesDTO(cursor: "c", measurements: [weight]))
            try await store.applyHistory(measurements: [], kind: "weight", cached: before)
            #expect(try ModelContext(container).fetch(FetchDescriptor<CachedMeasurement>()).map(\.remoteID) == [weight.id])
        }

        /// Logging out or resetting stops a read under way, as it does a sync: what it brings
        /// afterwards isn't stored in the cache that's about to be wiped.
        @Test func stoppingTheSyncsStopsAReadUnderWay() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.gate.hold("GET activities")
            let read = Task { try await engine.loadOlderActivities() }
            await server.gate.arrival(of: "GET activities")
            let stopping = Task { await engine.cancelSyncs() }
            server.gate.release("GET activities")
            await stopping.value
            await #expect(throws: CancellationError.self) { try await read.value }
            #expect(try cachedNames().count == 4)
        }

        /// The cursor starts right after the last page's last activity, so one added at the top
        /// while the list scrolls doesn't make one come twice, as an offset would.
        @Test func anActivityAddedMeanwhileNeitherRepeatsNorSkipsOne() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState {
                $0.activities.append(ActivityDTO.sample(name: "New", sport: "Run", start: .now + 60, meters: 3000, seconds: 900))
            }
            try await engine.loadOlderActivities()
            try await engine.loadOlderActivities()
            #expect(try cachedNames() == (0..<7).map { "Run \($0)" })  // the new one comes with the next pull
        }

        /// Once the cache starts over, where the last page ended no longer holds: it reads from
        /// the newest again, past what's cached, to the first page that brings any new.
        @Test func withoutWhereItEndedItGoesPastWhatsCached() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            cursors.forgetAll()
            #expect(await engine.olderActivitiesRemain() == nil)
            #expect(try await engine.loadOlderActivities())
            #expect(try cachedNames() == (0..<6).map { "Run \($0)" })
            #expect(requests("GET activities") == 5)  // the pull's 2, then 3 from the newest
        }

        /// An older page checks only the stretch it covers for activities deleted on the server;
        /// the last also those older than it. Newer ones, and changes still queued, stay.
        @Test func anOlderPageDropsOnlyWhatsGoneWithinIt() async throws {
            let store = await SyncStore.make(container: container)
            let all = server.withState { $0.activities }  // newest first
            try await store.applyActivities(all, complete: true)
            try await store.renameActivity(all[6].id, to: "Kept", onStrava: false)
            let cached = try await store.cachedActivityIDs()
            try await store.applyOlderActivities([all[2], all[4]], last: false, cached: cached)
            #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 4", "Run 5", "Kept"])
            try await store.applyOlderActivities([all[4]], last: true, cached: cached)
            #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 4", "Kept"])
        }

        @Test func theServerRefusesACursorItDidntGiveOrOneWithAnOffset() async throws {
            _ = try await makeEngine()
            await #expect(throws: APIError.http(status: 422, detail: "Not a cursor this server gave")) {
                try await api.send(API.activities(limit: 2, cursor: "not-a-cursor"))
            }
            let next = try #require(try await api.send(API.activities(limit: 2)).nextCursor)
            var both = API.activities(limit: 2, cursor: next)
            both.query.append(URLQueryItem(name: "offset", value: "2"))
            await #expect(throws: APIError.http(status: 422, detail: "Send cursor or offset, not both")) {
                try await api.send(both)
            }
        }

        // MARK: A chart's "All"

        /// Followed by its `Link` header to the end, so a page that ends among several measured at
        /// the same moment loses none; another kind's are left alone, and one gone is dropped.
        @Test func allOfAKindsMeasurementsFollowTheLinkHeader() async throws {
            let engine = try await makeEngine()
            let instant = Date.now - Self.day * 10
            server.withState { state in
                state.measurements = (0..<7).map { index in
                    // The 3rd, 4th and 5th at the same moment, across a page's end.
                    let at = (2...4).contains(index) ? instant : .now - Self.day * Double(index * 5)
                    return MeasurementDTO(
                        id: UUID(), kind: "weight", value: 70 + Double(index), unit: "kg", measuredAt: at,
                        source: "health", sourceName: "Scale", sampleID: UUID().uuidString
                    )
                } + [
                    MeasurementDTO(
                        id: UUID(), kind: "waist", value: 0.8, unit: "m", measuredAt: .now - Self.day * 400,
                        source: "manual", sourceName: nil, sampleID: nil
                    )
                ]
            }
            // One more, pulled, then deleted on the server.
            server.withState { state in
                state.measurements.append(MeasurementDTO(
                    id: UUID(), kind: "weight", value: 90, unit: "kg", measuredAt: .now - Self.day * 900,
                    source: "health", sourceName: "Scale", sampleID: UUID().uuidString
                ))
            }
            await engine.sync()
            server.withState { _ = $0.measurements.removeLast() }
            let before = requests("GET apple-health/measurements")

            try await engine.loadAllMeasurements(kind: "weight")
            #expect(requests("GET apple-health/measurements") == before + 3)  // 3, 3 and 1
            let cached = try ModelContext(container).fetch(FetchDescriptor<CachedMeasurement>())
            #expect(Set(cached.filter { $0.kind == "weight" }.map(\.value)) == Set((0..<7).map { 70 + Double($0) }))
            #expect(cached.contains { $0.kind == "waist" })

            try await engine.loadAllMeasurements(kind: "weight")  // read already, and still cached
            #expect(requests("GET apple-health/measurements") == before + 3)
        }

        /// A page of days at a time, back from the newest, with `until` the day before the
        /// oldest one read, until a page comes back short.
        @Test func allDaysArePagedBackWithUntil() async throws {
            let engine = try await makeEngine()
            server.withState { state in
                let template = state.days[0]
                state.days = (0..<8).map { offset in
                    var day = template
                    day.day = DayKey(date: .now - Self.day * Double(offset * 40))
                    return day
                }
            }
            try await engine.loadAllDays()
            #expect(requests("GET apple-health/daily") == 3)  // 3, 3 and 2
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<CachedDay>()) == 8)
            try await engine.loadAllDays()
            #expect(requests("GET apple-health/daily") == 3)
        }

        @Test func theDayBeforeCrossesMonthsAndYears() {
            #expect(DayKey(rawValue: "2027-03-01")?.dayBefore == DayKey(rawValue: "2027-02-28"))
            #expect(DayKey(rawValue: "2027-01-01")?.dayBefore == DayKey(rawValue: "2026-12-31"))
            #expect(DayKey(rawValue: "2028-03-01")?.dayBefore == DayKey(rawValue: "2028-02-29"))
        }
    }
}

/// Following a `Link` header: its next page, on the same server only.
@Suite("A list's Link header")
struct LinkHeaderTests {
    @Test func theNextPageIsReadFromTheHeader() {
        let header = #"</api/v1/apple-health/measurements?kind=weight&limit=500&cursor=eyJ0Ijo>; rel="next""#
        #expect(LinkedPage<MeasurementDTO>.nextTarget(header) == "/api/v1/apple-health/measurements?kind=weight&limit=500&cursor=eyJ0Ijo")
        #expect(LinkedPage<MeasurementDTO>.nextTarget(#"</a>; rel="prev", </b>; rel="next""#) == "/b")
        #expect(LinkedPage<MeasurementDTO>.nextTarget(#"</a>; rel="prev""#) == nil)
    }

    /// The login's token goes only to the server it belongs to, whatever address an answer gives.
    @Test func anAddressOnAnotherServerIsRefused() throws {
        let server = URL(string: "https://example.com/terminator")!
        var page = API.measurements(limit: 500)
        page.address = URL(string: "https://example.com/api/v1/apple-health/measurements?cursor=abc")
        let request = try APIClient.makeRequest(page, server: server, token: "abc")
        #expect(request.url?.absoluteString == "https://example.com/api/v1/apple-health/measurements?cursor=abc")
        for elsewhere in ["https://example.net/api/v1/x", "http://example.com/api/v1/x", "https://example.com:8443/api/v1/x"] {
            page.address = URL(string: elsewhere)
            #expect(throws: APIError.self) { try APIClient.makeRequest(page, server: server, token: "abc") }
        }
    }
}
