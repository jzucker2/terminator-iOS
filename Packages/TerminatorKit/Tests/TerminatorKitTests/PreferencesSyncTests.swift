import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// The user's preferences in the cache and the outbox (0.22.0), against the fake server.
    @Suite("Preferences offline", .serialized)
    struct PreferencesSyncTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        static let patch = "PATCH users/me/preferences"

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

        func profile() throws -> CachedProfile {
            try #require(try ModelContext(container).fetch(FetchDescriptor<CachedProfile>()).first)
        }

        func pending() throws -> [PendingOperation] {
            try ModelContext(container).fetch(FetchDescriptor<PendingOperation>())
        }

        func waits(_ group: PreferenceGroup) throws -> Bool {
            try group.waits(amongKeys: pending().map(\.entityKey))
        }

        func issues() throws -> [String] {
            try ModelContext(container).fetch(FetchDescriptor<SyncIssue>()).map(\.message)
        }

        func patches() -> Int {
            server.requests.filter { $0 == Self.patch }.count
        }

        @Test func aPullKeepsTheServersPreferences() async throws {
            let engine = try await makeEngine()
            #expect(await engine.sync().outcome == .succeeded)
            let user = server.withState { $0.user }
            let row = try profile()
            #expect(row.serverPreferences == Preferences(user))
            #expect(row.notificationKinds?.map(\.isOn) == [user.notifyRunShoes, user.notifyRunRename, user.notifyWorkout, user.notifyYoga])
            #expect(row.stretch == user.stretch)
            #expect(row.notifyRunAlways == user.notifyRunAlways)
            #expect(row.syncState == .synced)
        }

        @Test func aChangeOfflineShowsAtOnceAndIsSentLater() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changePreferences(PreferencesUpdate(units: "imperial"))
            try await engine.changePreferences(.notifications(.yoga, on: false))
            #expect(try profile().units == "imperial")
            #expect(try profile().notifyYoga == false)
            #expect(try profile().syncState == .pendingUpdate)
            #expect(try pending().count == 2)
            // A pull while they wait (its answer as the server has it) keeps them.
            try await engine.store.applyProfile(server.withState { $0.user })
            #expect(try profile().units == "imperial")
            #expect(try profile().notifyYoga == false)
            #expect(try profile().serverPreferences?.units == "metric")
            server.isOffline = false
            #expect(await engine.sync().outcome == .succeeded)
            #expect(server.withState { $0.user.units } == "imperial")
            #expect(server.withState { $0.user.notifyYoga } == false)
            #expect(try profile().syncState == .synced)
            #expect(try profile().serverPreferences?.units == "imperial")
            #expect(try pending().isEmpty)
        }

        @Test func onlyTheChangedSectionSaysItWaitsToBeSent() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            #expect(try !waits(.general))
            server.isOffline = true
            try await engine.changePreferences(PreferencesUpdate(units: "imperial"))
            #expect(try waits(.general))
            #expect(try !waits(.notifications))
            #expect(try !waits(.stretch))
            try await engine.changePreferences(.stretchWindow(hours: 5))
            #expect(try waits(.stretch))
            #expect(try !waits(.notifications))
            server.isOffline = false
            await engine.sync()
            #expect(try !waits(.general))
            #expect(try !waits(.stretch))
        }

        @Test func aChangeBeforeTheFirstPullSaysItWaitsToBeSent() async throws {
            // After updating to 0.22.0 the server's copy is empty until a pull, and changes queue.
            let engine = try await makeEngine()
            await engine.sync()
            let context = ModelContext(container)
            try #require(try context.fetch(FetchDescriptor<CachedProfile>()).first).serverPreferencesData = nil
            try context.save()
            server.isOffline = true
            try await engine.changePreferences(PreferencesUpdate(units: "imperial"))
            #expect(try waits(.general))
            #expect(try !waits(.notifications))
        }

        @Test func oneUpdateOfSeveralSettingsIsQueuedASettingAtATime() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changePreferences(PreferencesUpdate(units: "imperial", weekStart: "sunday"))
            #expect(try Set(pending().map(\.entityKey)) == ["preferences:units", "preferences:week_start"])
            server.isOffline = false
            await engine.sync()
            #expect(patches() == 2)
            #expect(server.withState { ($0.user.units, $0.user.weekStart) } == ("imperial", "sunday"))
        }

        @Test func twoChangesToOneSettingSendOnlyTheLast() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changePreferences(.stretchWindow(hours: 3))
            try await engine.changePreferences(.stretchWindow(hours: 5))
            #expect(try pending().count == 1)
            #expect(try profile().stretchWindowHours == 5)
            server.isOffline = false
            await engine.sync()
            #expect(patches() == 1)
            #expect(server.withState { $0.user.stretchWindowHours } == 5)
        }

        @Test func aRefusedChangeGivesTheServersBackAndSaysSo() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let window = try #require(try profile().stretchWindowHours)
            server.isOffline = true
            // Out of range: only the server refuses it (Settings offers 1 to 12).
            try await engine.changePreferences(.stretchWindow(hours: 20))
            try await engine.changePreferences(PreferencesUpdate(units: "imperial"))
            #expect(try profile().stretchWindowHours == 20)
            server.isOffline = false
            await engine.sync()
            #expect(try profile().stretchWindowHours == window)  // the server's again
            #expect(try profile().units == "imperial")  // the other change went through
            #expect(try profile().syncState == .synced)
            #expect(try issues().count == 1)
            #expect(try issues().first?.hasPrefix("Couldn't change a setting") == true)
            #expect(try pending().isEmpty)
        }

        @Test func aStepGoalOfNothingShowsNone() async throws {
            server.withState { $0.user.dailyStepGoal = 9000 }
            let engine = try await makeEngine()
            await engine.sync()
            #expect(try profile().dailyStepGoal == 9000)
            server.isOffline = true
            try await engine.changePreferences(PreferencesUpdate(dailyStepGoal: 0))
            #expect(try profile().dailyStepGoal == nil)
            server.isOffline = false
            await engine.sync()
            #expect(server.withState { $0.user.dailyStepGoal } == nil)
            #expect(try profile().dailyStepGoal == nil)
        }

        @Test func aChangeMadeWhileOneIsBeingSentWaitsBesideIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.gate.hold(Self.patch)
            try await engine.changePreferences(PreferencesUpdate(units: "imperial"))
            await server.gate.arrival(of: Self.patch)  // being sent
            try await engine.changePreferences(PreferencesUpdate(units: "metric"))
            #expect(try pending().count == 2)  // the one being sent isn't replaced
            #expect(try profile().units == "metric")
            server.gate.release(Self.patch)
            await engine.sync()
            await engine.sync()
            #expect(server.withState { $0.user.units } == "metric")
            #expect(try profile().units == "metric")
            #expect(try profile().syncState == .synced)
        }

        @Test func sentAgainAfterALostAnswerSetsTheSame() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changePreferences(.notifications(.runShoes, on: false))
            // As if an earlier try was stored and its answer lost.
            server.withState { $0.user.notifyRunShoes = false }
            server.isOffline = false
            await engine.sync()
            #expect(server.withState { $0.user.notifyRunShoes } == false)
            #expect(try profile().notifyRunShoes == false)
            #expect(try profile().syncState == .synced)
        }

        @Test func nothingIsQueuedBeforeTheFirstPull() async throws {
            let engine = try await makeEngine()
            try await engine.changePreferences(PreferencesUpdate(units: "imperial"))
            #expect(try pending().isEmpty)
        }

        @Test func aVersion8StoreOnDiskMigratesAndShowsTheSwitchesAfterAPull() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let user = server.withState { $0.user }
            let activity = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV8.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let row = SchemaV8.CachedProfile(userID: user.id, email: user.email, units: "imperial")
                row.weekStart = "sunday"
                row.dailyStepGoal = 9000
                context.insert(row)
                context.insert(try PendingOperation(operation: .renameActivity(activityID: activity, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = try TerminatorStore.makeContainer(url: url)
            let context = ModelContext(migrated)
            let row = try #require(try context.fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(row.units == "imperial")
            #expect(row.weekStart == "sunday")
            #expect(row.dailyStepGoal == 9000)
            #expect(row.notificationKinds == nil)  // until the next pull
            #expect(row.stretch == nil)
            #expect(row.serverPreferences == nil)
            #expect(row.syncState == .synced)
            #expect(try context.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: activity, name: "Mine", onStrava: false))

            // A change before that pull still shows, and the pull keeps it.
            let store = await SyncStore.make(container: migrated)
            try await store.changePreferences(PreferencesUpdate(units: "metric"))
            try await store.applyProfile(user)
            let pulled = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(pulled.units == "metric")
            #expect(pulled.notificationKinds != nil)
            #expect(pulled.serverPreferences == Preferences(user))
            #expect(pulled.syncState == .pendingUpdate)
        }

        /// 0.23.0 (SchemaV10): a 0.22.0 store, with its profile's server copy stored as JSON
        /// without the server's 0.68.0's preferences, a queued change and an activity.
        @Test func aVersion9StoreOnDiskMigratesAndFillsTheNewFieldsOnThePull() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let user = server.withState { $0.user }
            let run = server.withState { $0.activities[0] }
            // What 0.22.0 stored: its `Preferences`, which had none of 0.68.0's keys.
            var stored = try #require(
                try JSONSerialization.jsonObject(with: JSONCoding.makeEncoder().encode(Preferences(user))) as? [String: Any]
            )
            for key in ["notifySyncDone", "checkInReminders", "checkInReminderHour"] {
                #expect(stored.removeValue(forKey: key) != nil, "\(key)")
            }
            do {
                let schema = Schema(versionedSchema: SchemaV9.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let row = SchemaV9.CachedProfile(userID: user.id, email: user.email, units: "imperial")
                row.notifyYoga = false
                row.stretchWindowHours = 5
                row.serverPreferencesData = try JSONSerialization.data(withJSONObject: stored)
                context.insert(row)
                context.insert(SchemaV9.CachedActivity(remoteID: run.id, stravaID: run.stravaID, displayName: "Morning run"))
                context.insert(try PendingOperation(operation: .updatePreferences(.stretchWindow(hours: 5))))
                try context.save()
            }
            let migrated = try TerminatorStore.makeContainer(url: url)
            let context = ModelContext(migrated)
            let row = try #require(try context.fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(row.units == "imperial")
            #expect(row.notifyYoga == false)
            #expect(row.stretchWindowHours == 5)
            #expect(row.notifySyncDone == nil)  // until the next pull
            #expect(row.checkInReminders == nil)
            #expect(row.checkInReminderHour == nil)
            // 0.22.0's server copy still reads, without the new preferences.
            let copy = try #require(row.serverPreferences)
            #expect(copy.stretchWindowHours == user.stretchWindowHours)
            #expect(copy.notifySyncDone == nil)
            let activity = try #require(try context.fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(activity.displayName == "Morning run")
            #expect(activity.detailsFetchedAt == nil)
            #expect(try context.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .updatePreferences(.stretchWindow(hours: 5)))

            // The pull fills them in, and keeps the queued change.
            var detailed = run
            detailed.detailsFetchedAt = ServerDate.parse("2026-12-16T07:00:05Z")
            let store = await SyncStore.make(container: migrated)
            try await store.applyProfile(user)
            try await store.storeActivity(detailed)
            let pulled = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(pulled.notifySyncDone == user.notifySyncDone)
            #expect(pulled.checkInReminderHour == user.checkInReminderHour)
            #expect(pulled.serverPreferences == Preferences(user))
            #expect(pulled.stretchWindowHours == 5)  // still queued
            let pulledRun = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(pulledRun.detailsFetchedAt == detailed.detailsFetchedAt)
        }

        /// A 0.23.0 store (SchemaV10) on disk, with a queued time zone change and a server copy
        /// without `timeZone`, opens as SchemaV11; the pull fills in the time zone and an
        /// activity's full details, and keeps the queued change.
        @Test func aVersion10StoreOnDiskMigratesAndFillsTheNewFieldsOnThePull() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let user = server.withState { $0.user }
            let run = try #require(server.withState { $0.activities.first { $0.detailsFetchedAt != nil } })
            // What 0.23.0 stored: its `Preferences`, which had no time zone.
            var stored = try #require(
                try JSONSerialization.jsonObject(with: JSONCoding.makeEncoder().encode(Preferences(user))) as? [String: Any]
            )
            #expect(stored.removeValue(forKey: "timeZone") != nil)
            do {
                let schema = Schema(versionedSchema: SchemaV10.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                let row = SchemaV10.CachedProfile(userID: user.id, email: user.email, units: "metric")
                row.checkInReminderHour = 8
                row.serverPreferencesData = try JSONSerialization.data(withJSONObject: stored)
                context.insert(row)
                let activity = SchemaV10.CachedActivity(remoteID: run.id, stravaID: run.stravaID, displayName: "Tempo")
                activity.detailsFetchedAt = run.detailsFetchedAt
                activity.activityDescription = "Steady"
                context.insert(activity)
                context.insert(try PendingOperation(operation: .updatePreferences(.timeZone("Asia/Tokyo"))))
                try context.save()
            }
            let migrated = try TerminatorStore.makeContainer(url: url)
            let context = ModelContext(migrated)
            let row = try #require(try context.fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(row.checkInReminderHour == 8)
            #expect(row.timeZone == nil)  // until the next pull
            #expect(try #require(row.serverPreferences).timeZone == nil)  // 0.23.0's copy still reads
            let activity = try #require(try context.fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(activity.activityDescription == "Steady")
            #expect(activity.caloriesKcal == nil && activity.details == nil)
            #expect(activity.needsDetails)  // fetched on the server, not here: its page asks for them

            // The pull fills them in, and keeps the queued change on show.
            let store = await SyncStore.make(container: migrated)
            try await store.applyProfile(user)
            try await store.storeActivity(server.withState { Self.listed($0.activities.first { $0.id == run.id }) })
            var pulled = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(pulled.caloriesKcal == run.caloriesKcal && pulled.perceivedExertion == run.perceivedExertion)
            #expect(pulled.needsDetails)  // a page doesn't carry laps
            try await store.storeActivity(run)  // as its own endpoint answers
            pulled = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(pulled.details == run.details)
            #expect(!pulled.needsDetails)
            let profile = try #require(try ModelContext(migrated).fetch(FetchDescriptor<CachedProfile>()).first)
            #expect(profile.serverPreferences?.timeZone?.isEmpty == true)  // the server's
            #expect(profile.timeZone == "Asia/Tokyo")  // still queued
        }

        /// An answer that took its time, older than what a later fetch stored, is dropped: an
        /// incremental sync wouldn't bring the newer ones again.
        @Test func anOlderAnswerDoesntPutBackOlderDetails() async throws {
            let container = try TerminatorStore.makeContainer(inMemory: true)
            let store = await SyncStore.make(container: container)
            var older = try #require(server.withState { $0.activities.first { $0.detailsFetchedAt != nil } })
            var newer = older
            newer.detailsFetchedAt = older.detailsFetchedAt.map { $0 + 60 }
            newer.details?.laps.removeLast()
            newer.perceivedExertion = 9
            try await store.storeActivity(newer)
            try await store.storeActivity(older)  // the slow one
            var row = try #require(try ModelContext(container).fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(row.detailsFetchedAt == newer.detailsFetchedAt && row.perceivedExertion == 9)
            #expect(row.details == newer.details)
            older.detailsFetchedAt = nil  // one from before any fetch: older too
            try await store.storeActivity(older)
            row = try #require(try ModelContext(container).fetch(FetchDescriptor<CachedActivity>()).first)
            #expect(row.detailsFetchedAt == newer.detailsFetchedAt)
        }

        /// An activity as a page or `/changes` has it: no `raw`.
        private static func listed(_ activity: ActivityDTO?) -> ActivityDTO {
            var listed = activity ?? .sample(name: "?", sport: "Run", start: .now, meters: 0, seconds: 0)
            listed.details = nil
            return listed
        }
    }
}

@Suite("A preferences change, a setting at a time")
struct PreferencesUpdatePartsTests {
    @Test func eachSettingIsAPartOfItsOwn() {
        let update = PreferencesUpdate(units: "imperial", weekStart: "sunday", dailyStepGoal: 0)
        #expect(update.parts == [
            PreferencesUpdate(units: "imperial"), PreferencesUpdate(weekStart: "sunday"), PreferencesUpdate(dailyStepGoal: 0)
        ])
        #expect(update.parts.map(\.fieldNames) == ["units", "week_start", "daily_step_goal"])
        #expect(PreferencesUpdate.notifications(.yoga, on: false).fieldNames == "notify_yoga")
        #expect(PreferencesUpdate.stretchWindow(hours: 2).fieldNames == "stretch_window_h")
        #expect(PreferencesUpdate().parts.isEmpty)
    }

    /// Every setting is in exactly one section of Settings, so a new one can't miss its "not sent
    /// yet" note.
    @Test func eachSettingIsInOneSection() {
        var every = PreferencesUpdate(units: "imperial", weekStart: "sunday", dailyStepGoal: 0)
        every.notifyNewActivities = true
        every.notifyAlways = true
        every.notifyRunAlways = true
        every.notifyRunShoes = true
        every.notifyRunRename = true
        every.notifyWorkout = true
        every.notifyYoga = true
        every.stretchReminders = true
        every.stretchWindowHours = 2
        every.notifySyncDone = true
        every.checkInReminders = true
        every.checkInReminderHour = 7
        every.timeZone = "Asia/Tokyo"
        every.lookUpWeather = true
        every.lookUpAirQuality = true
        every.lookUpOpenMeteo = true
        #expect(every.parts.count == 19)
        for part in every.parts {
            let key = OutboxOperation.updatePreferences(part).entityKey
            #expect(PreferenceGroup.allCases.filter { $0.waits(amongKeys: [key]) }.count == 1, "\(key)")
        }
        #expect(!PreferenceGroup.general.waits(amongKeys: ["gear:g1", "preferences:notify_yoga"]))
    }

    @Test func aQueuedChangeReadsBackAsItWasQueued() throws {
        let operation = OutboxOperation.updatePreferences(.stretch(on: false))
        let data = try JSONCoding.makeEncoder().encode(operation)
        #expect(try JSONCoding.makeDecoder().decode(OutboxOperation.self, from: data) == operation)
        #expect(operation.entityKey == "preferences:stretch_reminders")
    }
}
