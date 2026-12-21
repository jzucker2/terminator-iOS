import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// An activity's route (`summary_polyline`), decoded as the server's web app decodes it (0.41.0).
struct RouteTests {
    /// Google's own example for its encoded polyline format.
    @Test func decodesGooglesExample() {
        let points = RoutePolyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        #expect(points == [
            RoutePolyline.Point(latitude: 38.5, longitude: -120.2),
            RoutePolyline.Point(latitude: 40.7, longitude: -120.95),
            RoutePolyline.Point(latitude: 43.252, longitude: -126.453)
        ])
    }

    /// Cut short, it keeps the points before the cut, as the server does; nothing, or what isn't
    /// a polyline, gives no points rather than a crash.
    @Test func keepsWhatDecodesCleanly() {
        #expect(RoutePolyline.decode("_p~iF~ps|U_ulLnnqC_mqN").count == 2)
        #expect(RoutePolyline.decode("").isEmpty)
        #expect(RoutePolyline.decode("  ").isEmpty)
        #expect(RoutePolyline.decode(String(repeating: "~", count: 40)).isEmpty)
    }

    /// The outline keeps the route's proportions within the longer side, north up.
    @Test func theShapeKeepsItsProportionsNorthUp() throws {
        let points = [
            RoutePolyline.Point(latitude: 0, longitude: 0),
            RoutePolyline.Point(latitude: 0.001, longitude: 0.002)
        ]
        let shape = try #require(RoutePolyline.shape(points))
        #expect(shape.width == 1)
        #expect(abs(shape.height - 0.5) < 0.001)
        // The start is south-west: left and at the bottom.
        #expect(shape.points.first?.x == 0 && abs((shape.points.first?.y ?? 0) - shape.height) < 0.001)
        #expect(shape.points.last?.x == 1 && shape.points.last?.y == 0)
        #expect(RoutePolyline.shape(Array(points.prefix(1))) == nil)
    }

    /// A route across the ±180° meridian keeps together: its outline is as narrow as the route,
    /// not the width of the world.
    @Test func aRouteAcrossTheDateLineStaysTogether() throws {
        let points = [
            RoutePolyline.Point(latitude: -16.0, longitude: 179.999),
            RoutePolyline.Point(latitude: -16.001, longitude: -179.999)
        ]
        let last = try #require(RoutePolyline.continuous(points).last)
        #expect(abs(last.longitude - 180.001) < 1e-9)
        let shape = try #require(RoutePolyline.shape(points))
        #expect(shape.width == 1 && shape.height < 1)
        #expect(abs(RoutePolyline.wrapped(longitude: 180.001) + 179.999) < 1e-9)
        #expect(RoutePolyline.wrapped(longitude: -122.5) == -122.5)
    }

    /// The fake server's sample loop decodes to a closed loop of nine points.
    @Test func theSampleRouteIsALoop() {
        let points = RoutePolyline.decode(FakeTerminatorServer.sampleRoute)
        #expect(points.count == 9)
        #expect(points.first == points.last)
    }

    @Test func anActivityReadsItsRoute() throws {
        let json = """
        {"id": "\(UUID().uuidString)", "strava_id": 1, "name": "Morning Run",
         "summary_polyline": "_p~iF~ps|U_ulLnnqC_mqNvxq`@", "missing": []}
        """
        let activity = try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(json.utf8))
        #expect(activity.summaryPolyline == "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        let none = json.replacingOccurrences(of: "\"_p~iF~ps|U_ulLnnqC_mqNvxq`@\"", with: "null")
        #expect(try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(none.utf8)).summaryPolyline == nil)
    }

    /// A cursor kept before 0.41.0 would skip the route of every activity not changed since, so
    /// it's dropped and the next pull is a full one.
    @Test func aCursorFromBefore0410IsDropped() throws {
        let suite = "RouteTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try #require(URL(string: "https://terminator.example.com"))
        let user = UUID()
        defaults.set(["\(server.absoluteString) \(user.uuidString.lowercased())": "old"], forKey: "changesCursors.v4")
        let cursors = ChangesCursors(defaults: defaults)
        #expect(cursors.cursor(server: server, user: user) == nil)
        #expect(defaults.object(forKey: "changesCursors.v4") == nil)
    }
}

extension StoreSuites {
    /// The route in the cache (SchemaV15, 0.41.0).
    @Suite("Routes in the cache", .serialized)
    struct RouteStoreTests {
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

        /// A pull keeps each activity's route, and a later change to it on the server replaces it.
        @Test func aPullKeepsTheRouteAndItsChanges() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            #expect(try activity(id)?.summaryPolyline == FakeTerminatorServer.sampleRoute)
            #expect(try activity(id)?.attribution == "Garmin Forerunner 265")
            server.withState { $0.activities[0].summaryPolyline = nil }
            #expect(await engine.sync(.everything).outcome == .succeeded)
            #expect(try activity(id)?.summaryPolyline == nil)
        }

        /// A 0.40.0 store (SchemaV14) on disk, with an activity and a change queued, opens as
        /// SchemaV15 with no route yet, and keeps the rest.
        @Test func aVersion14StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV14.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let run = SchemaV14.CachedActivity(remoteID: id, stravaID: 42, displayName: "Morning Run")
                run.conditionsData = Data("{}".utf8)
                context.insert(run)
                context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            let run = try #require(try migrated.fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(run.remoteID == id && run.displayName == "Morning Run" && run.conditionsData == Data("{}".utf8))
            #expect(run.summaryPolyline == nil)
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
        }
    }
}
