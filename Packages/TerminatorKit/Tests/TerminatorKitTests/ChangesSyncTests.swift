import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Pulling only what changed (`GET /changes`), against the fake server, which answers with what
    /// differs from what each cursor stood for.
    @Suite("Pulling only what changed", .serialized)
    struct ChangesSyncTests {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let container: ModelContainer
        let api: APIClient
        let cursors = ChangesCursors.inMemory()
        let clock = TestClock()

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: credentials)
        }

        func makeEngine(container: ModelContainer? = nil) async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            return SyncEngine(
                api: api, store: await SyncStore.make(container: container ?? self.container), cursors: cursors, now: clock.now
            )
        }

        func fetch<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
            try ModelContext(container).fetch(FetchDescriptor<Model>())
        }

        /// The requests a sync sent, from the time this is called.
        func requests(during sync: () async -> Void) async -> [String] {
            let before = server.requests.count
            await sync()
            return Array(server.requests.dropFirst(before))
        }

        @Test func theFirstSyncPullsEverythingAndTheNextOnlyWhatChanged() async throws {
            let engine = try await makeEngine()
            let first = await requests { #expect(await engine.sync().outcome == .succeeded) }
            #expect(first.contains("GET activities"))
            #expect(first.contains("GET gear"))
            #expect(try fetch(CachedActivity.self).count == 4)

            let second = await requests { #expect(await engine.sync().outcome == .succeeded) }
            #expect(server.withState { $0.changesAsked } == [nil, "cursor-1"])
            for route in ["GET activities", "GET apple-health/measurements", "GET apple-health/daily", "GET gear", "GET injuries"] {
                #expect(!second.contains(route), "\(route) pulled again")
            }
            // What isn't in `/changes` is pulled as before.
            #expect(second.contains("GET users/me"))
            #expect(second.contains("GET home"))
            #expect(try fetch(CachedActivity.self).count == 4)
            #expect(try fetch(CachedDay.self).count == 5)
        }

        @Test func changesAndDeletionsElsewhereReachTheCache() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let (renamed, gone, waist) = server.withState { state in
                state.activities[1].name = "Leg Day, heavy"
                let gone = state.activities.removeLast().id
                let waist = state.measurements.removeLast().id
                state.measurements.append(
                    MeasurementDTO(
                        id: UUID(), kind: "weight", value: 74.1, unit: "kg", measuredAt: .now,
                        source: "health", sourceName: "Withings", sampleID: UUID().uuidString
                    )
                )
                state.days[0].steps = 12_345
                state.days.removeLast()
                return (state.activities[1].id, gone, waist)
            }
            let sent = await requests { await engine.sync() }
            #expect(!sent.contains("GET activities"))
            let activities = try fetch(CachedActivity.self)
            #expect(activities.count == 3)
            #expect(!activities.contains { $0.remoteID == gone })
            #expect(activities.first { $0.remoteID == renamed }?.displayName == "Leg Day, heavy")
            let measurements = try fetch(CachedMeasurement.self)
            #expect(measurements.map(\.kind).sorted() == ["weight", "weight"])
            #expect(!measurements.contains { $0.remoteID == waist })
            let days = try fetch(CachedDay.self)
            #expect(days.count == 4)
            let today = server.withState { $0.days[0].day.rawValue }
            #expect(days.first { $0.dayKey == today }?.steps == 12_345)
        }

        @Test func aDayDeletedAndSentAgainIsKept() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            // Deleted, then sent again from Health with a new total: the server lists it in
            // `deleted` and in `days`, and deletions are applied first.
            var again = try #require(server.withState { $0.days.first })
            again.steps = 777
            try await engine.store.applyChanges(
                ChangesDTO(cursor: "c", days: [again], deleted: ChangesDTO.Deleted(days: [again.day]))
            )
            #expect(try fetch(CachedDay.self).first { $0.dayKey == again.day.rawValue }?.steps == 777)
            #expect(try fetch(CachedDay.self).count == 5)
        }

        @Test func gearAndInjuriesComeWholeWhenTheyChange() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { state in
                state.gear.removeAll { $0.id == "g1003" }
                state.gear[1].name = "Race flats, new laces"
                // A check-in on the ankle, which is over: it comes in the answer's `check_ins`
                // (the server's 0.66.0), and the ankle's old ones in `deleted.check_ins`.
                state.injuries[1].checkIns = [
                    CheckInDTO(
                        id: UUID(), checkedOn: DayKey(date: .now - 86400 * 95), pain: 2, feeling: .better, note: nil, createdAt: .now
                    )
                ]
            }
            let sent = await requests { await engine.sync() }
            #expect(!sent.contains("GET gear"))
            #expect(!sent.contains("GET injuries"))
            let gear = try fetch(CachedGear.self)
            #expect(!gear.contains { $0.gearID == "g1003" })
            #expect(gear.first { $0.gearID == "g1002" }?.name == "Race flats, new laces")
            let ankle = try #require(try fetch(CachedInjury.self).first { $0.name == "Sprained ankle" })
            #expect(try fetch(CachedCheckIn.self).filter { $0.injuryLocalID == ankle.localID }.map(\.pain) == [2])
        }

        @Test func aChangeStillQueuedStaysOnShow() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            // The rename can't be sent yet; meanwhile the activity changes on Strava.
            server.withState { $0.failingRoutes["POST activities"] = 503 }
            try await engine.renameActivity(id, to: "Hill repeats", onStrava: true)
            server.withState { state in
                state.activities[0].distanceMeters = 9000
                state.activities[0].name = "Afternoon Run"
            }
            await engine.sync()
            let row = try #require(try fetch(CachedActivity.self).first { $0.remoteID == id })
            #expect(row.displayName == "Hill repeats")
            #expect(row.distanceMeters == 9000)
            #expect(row.syncState == .pendingUpdate)
        }

        @Test func anActivityDeletedElsewhereKeepsAChangeQueuedUntilItsRefused() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            server.withState { $0.failingRoutes["POST activities"] = 503 }
            try await engine.renameActivity(id, to: "Hill repeats", onStrava: true)
            server.withState { _ = $0.activities.removeFirst() }
            await engine.sync()
            // A pull never loses a change still queued.
            #expect(try fetch(CachedActivity.self).first { $0.remoteID == id }?.displayName == "Hill repeats")
            // The rename is sent and refused as gone (a 404), says so, and that removes the row,
            // though the deletion isn't listed again.
            server.withState { $0.failingRoutes = [:] }
            clock.passRetryWait()
            await engine.sync()
            #expect(try fetch(PendingOperation.self).isEmpty)
            #expect(try fetch(SyncIssue.self).count == 1)
            #expect(try !fetch(CachedActivity.self).contains { $0.remoteID == id })
        }

        @Test func aChangeToWhatActivitiesNeedPullsThemAgain() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            // A new default pair: every run's `missing` may change.
            server.withState { state in
                for index in state.gear.indices where state.gear[index].kind == "shoe" {
                    state.gear[index].isDefault = state.gear[index].id == "g1002"
                }
            }
            let sent = await requests { await engine.sync() }
            #expect(sent.contains("GET activities"))
        }

        @Test func theServerCanSayToStartAgain() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.changesResetsAlways = true }
            server.withState { _ = $0.activities.removeFirst() }
            let sent = await requests { await engine.sync() }
            #expect(sent.contains("GET activities"))
            #expect(try fetch(CachedActivity.self).count == 3)
            // And the reset's cursor is kept for next time.
            server.withState { $0.changesResetsAlways = false }
            await engine.sync()
            #expect(server.withState { $0.changesAsked.last } == "cursor-2")
        }

        @Test func pullingToRefreshPullsEverything() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let sent = await requests { await engine.sync(.everything) }
            #expect(server.withState { $0.changesAsked } == [nil, nil])
            #expect(sent.contains("GET activities"))
        }

        @Test func aNewCacheDoesntUseACursorFromBefore() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            // Started over: a new, empty cache, with the cursor still kept.
            let fresh = try TerminatorStore.makeContainer(inMemory: true)
            let again = try await makeEngine(container: fresh)
            await again.sync()
            #expect(server.withState { $0.changesAsked } == [nil, nil])
            #expect(try ModelContext(fresh).fetch(FetchDescriptor<CachedActivity>()).count == 4)
        }

        @Test func theCursorIsKeptOnlyOnceEverythingIsStored() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["GET home"] = 500 }
            #expect(await engine.sync().outcome != .succeeded)
            server.withState { $0.failingRoutes = [:] }
            await engine.sync()
            // The failed sync's cursor (cursor-2) was never kept: asked from cursor-1 both times.
            #expect(server.withState { $0.changesAsked } == [nil, "cursor-1", "cursor-1"])
        }

        @Test func anOldActivityDeletedElsewhereGoesAfterARestart() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.last?.id })
            server.withState { $0.failingRoutes["POST activities"] = 503 }
            // Queued through the store, so no send starts in the background: a second engine
            // below stands for the app after a restart, and two must not send at once.
            try await engine.store.renameActivity(id, to: "Hill repeats", onStrava: true)
            server.withState { _ = $0.activities.removeLast() }
            await engine.sync()
            // The app quits, and the activity is older than any full pull would cover: the
            // rename's 404 alone removes it.
            server.withState { $0.failingRoutes = [:] }
            clock.passRetryWait()
            let again = SyncEngine(api: api, store: await SyncStore.make(container: container), cursors: cursors, now: clock.now)
            await again.sync(pull: false)
            #expect(try !fetch(CachedActivity.self).contains { $0.remoteID == id })
            #expect(try fetch(SyncIssue.self).count == 1)
        }

        @Test func aRefusalIsRememberedAfterARestart() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            server.withState { $0.failingRoutes["POST activities"] = 422 }
            try await engine.store.renameActivity(id, to: "Nope", onStrava: true)
            await engine.sync(pull: false)
            server.withState { $0.failingRoutes = [:] }
            // A new engine (the app restarted) with the same kept cursors: the refusal forgot the
            // cursor, so its first pull is everything and puts the name back.
            let again = SyncEngine(api: api, store: await SyncStore.make(container: container), cursors: cursors)
            let sent = await requests { await again.sync() }
            #expect(sent.contains("GET activities"))
            #expect(try fetch(CachedActivity.self).first { $0.remoteID == id }?.displayName == "Morning Run")
        }

        @Test func aRefusalIsRememberedWhenTheSameSendThenFails() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            // A rename the server refuses, then a gear change that's under way when the phone
            // goes offline: the push throws after the refusal.
            server.withState { $0.failingRoutes["POST activities"] = 422 }
            try await engine.renameActivity(id, to: "Nope", onStrava: true)
            server.gate.hold("PATCH gear/g1002")
            try await engine.changeGear("g1002", .running(true))
            let sending = Task { await engine.sync(pull: false) }
            await server.gate.arrival(of: "PATCH gear/g1002")
            server.isOffline = true
            server.gate.release("PATCH gear/g1002")
            #expect(await sending.value.outcome == .offline)
            server.withState { $0.failingRoutes = [:] }
            server.isOffline = false
            let sent = await requests { await engine.sync() }
            #expect(sent.contains("GET activities"))
            #expect(try fetch(CachedActivity.self).first { $0.remoteID == id }?.displayName == "Morning Run")
        }

        @Test func aRefusedChangeBringsTheServersValuesBack() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let id = try #require(server.withState { $0.activities.first?.id })
            server.withState { $0.failingRoutes["POST activities"] = 422 }
            try await engine.renameActivity(id, to: "Nope", onStrava: true)
            await engine.sync(pull: false)
            server.withState { $0.failingRoutes = [:] }
            // Nothing changed on the server, so only a full pull puts the name back.
            let sent = await requests { await engine.sync() }
            #expect(sent.contains("GET activities"))
            #expect(try fetch(CachedActivity.self).first { $0.remoteID == id }?.displayName == "Morning Run")
            // And the next is only changes again.
            let next = await requests { await engine.sync() }
            #expect(!next.contains("GET activities"))
        }
    }
}

@Suite("Changes since a time")
struct ChangesDecodingTests {
    @Test func decodesTheServersAnswer() throws {
        let json = """
        {"cursor": "eyJ2IjoxfQ", "reset": false, "refetch_activities": true,
         "activities": [], "measurements": [], "days": [], "gear": null, "injuries": [],
         "check_ins": [{"id": "7c1e2d3f-4a5b-4c6d-8e7f-901a2b3c4d5e", "injury_id": "1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d",
                        "checked_on": "2026-12-18", "pain": 3, "feeling": null, "note": null,
                        "created_at": "2026-12-18T08:30:00.123456Z", "client_id": null}],
         "deleted": {"activities": ["5b8f2a0e-1c3d-4e5f-8a9b-0c1d2e3f4a5b"], "measurements": [], "days": ["2026-12-01"],
                     "check_ins": ["2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e"]}}
        """
        let changes = try JSONCoding.makeDecoder().decode(ChangesDTO.self, from: Data(json.utf8))
        #expect(changes.cursor == "eyJ2IjoxfQ")
        #expect(changes.refetchActivities)
        #expect(changes.gear == nil)
        #expect(changes.injuries == [])
        #expect(changes.deleted.activities.count == 1)
        #expect(changes.deleted.days == [DayKey(rawValue: "2026-12-01")])
        // The server's 0.66.0: check-ins added, each with its injury, and those deleted.
        let added = try #require(changes.checkIns.first)
        #expect(added.injuryID == UUID(uuidString: "1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d"))
        #expect(added.checkIn.checkedOn == DayKey(rawValue: "2026-12-18"))
        #expect(added.checkIn.pain == 3)
        #expect(changes.deleted.checkIns == [UUID(uuidString: "2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e")!])
    }

    @Test func aResetHasOnlyItsCursor() throws {
        let changes = try JSONCoding.makeDecoder().decode(ChangesDTO.self, from: Data(#"{"cursor": "c", "reset": true}"#.utf8))
        #expect(changes.reset)
        #expect(changes.activities.isEmpty && changes.deleted == ChangesDTO.Deleted())
    }

    @Test func cursorsAreKeptByServerAndAccountAndForgottenTogether() throws {
        let suite = "ChangesCursorsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cursors = ChangesCursors(defaults: defaults)
        let server = try #require(URL(string: "https://terminator.example.com"))
        let other = try #require(URL(string: "http://192.0.2.10:8000"))
        let user = UUID()
        cursors.set("one", server: server, user: user)
        cursors.set("two", server: other, user: user)
        #expect(ChangesCursors(defaults: defaults).cursor(server: server, user: user) == "one")
        #expect(cursors.cursor(server: other, user: user) == "two")
        #expect(cursors.cursor(server: server, user: UUID()) == nil)
        cursors.forgetAll()
        #expect(cursors.cursor(server: server, user: user) == nil)
        #expect(cursors.cursor(server: other, user: user) == nil)
    }

    /// A cursor kept before 0.19.0 may be older than the server's recording of check-ins'
    /// deletions, so it's dropped: the first pull after updating is a full one.
    @Test func aCursorFromBefore0190IsDropped() throws {
        let suite = "ChangesCursorsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try #require(URL(string: "https://terminator.example.com"))
        let user = UUID()
        defaults.set(["\(server.absoluteString) \(user.uuidString.lowercased())": "old"], forKey: "changesCursors")
        let cursors = ChangesCursors(defaults: defaults)
        #expect(cursors.cursor(server: server, user: user) == nil)
        #expect(defaults.object(forKey: "changesCursors") == nil)
    }

    /// One kept before 0.23.0 would skip activities' `detailsFetchedAt` for every activity not
    /// changed since, so it's dropped too.
    @Test func aCursorFromBefore0230IsDropped() throws {
        let suite = "ChangesCursorsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try #require(URL(string: "https://terminator.example.com"))
        let user = UUID()
        defaults.set(["\(server.absoluteString) \(user.uuidString.lowercased())": "old"], forKey: "changesCursors.v2")
        let cursors = ChangesCursors(defaults: defaults)
        #expect(cursors.cursor(server: server, user: user) == nil)
        #expect(defaults.object(forKey: "changesCursors.v2") == nil)
        cursors.set("new", server: server, user: user)
        #expect(ChangesCursors(defaults: defaults).cursor(server: server, user: user) == "new")  // kept from now on
    }

    /// One kept before 0.24.0 would skip the new full details' values (calories, temperature,
    /// perceived exertion) for every activity not changed since, so it's dropped too.
    @Test func aCursorFromBefore0240IsDropped() throws {
        let suite = "ChangesCursorsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try #require(URL(string: "https://terminator.example.com"))
        let user = UUID()
        defaults.set(["\(server.absoluteString) \(user.uuidString.lowercased())": "old"], forKey: "changesCursors.v3")
        let cursors = ChangesCursors(defaults: defaults)
        #expect(cursors.cursor(server: server, user: user) == nil)
        #expect(defaults.object(forKey: "changesCursors.v3") == nil)
    }
}
