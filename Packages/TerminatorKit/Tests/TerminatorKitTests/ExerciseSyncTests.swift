import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Exercises and poses in the cache and the outbox, against the fake server.
    @Suite("Exercises and yoga poses offline", .serialized)
    struct ExerciseSyncTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func makeEngine(pageSize: Int = 500, read: Bool = true) async throws -> SyncEngine {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            var limits = SyncEngine.Limits()
            limits.exercisePageSize = pageSize
            let engine = SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits)
            if read { try await engine.refreshExercises() }
            return engine
        }

        func rows() throws -> [CachedExercise] { try ModelContext(container).fetch(FetchDescriptor<CachedExercise>()) }
        func row(_ name: String) throws -> CachedExercise? { try rows().first { $0.name == name } }
        func issues() throws -> [String] { try ModelContext(container).fetch(FetchDescriptor<SyncIssue>()).map(\.message) }
        func queued() throws -> Int { try ModelContext(container).fetchCount(FetchDescriptor<PendingOperation>()) }
        func asked(_ line: String) -> Int { server.requests.count { $0 == line } }
        func theirs(_ id: UUID) -> ExerciseDTO? { server.withState { $0.exercises.theirs[id] } }
        func onServer(_ name: String) throws -> ExerciseDTO {
            try #require(server.withState { $0.exercises.all.first { $0.fields.name == name } })
        }

        /// On the store, so no sync of its own is sending while the test looks or changes it again.
        func edit(_ engine: SyncEngine, _ row: CachedExercise, _ change: (inout ExerciseFields) -> Void) async throws {
            var fields = row.fields
            change(&fields)
            try await engine.store.updateExercise(row.localID, from: row.fields, to: fields)
        }

        /// The user's own, as if added on the web.
        @discardableResult
        func addOnTheWeb(_ name: String) -> UUID {
            let item = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: name))
            server.withState { $0.exercises.theirs[item.id] = item }
            return item.id
        }

        // MARK: Reading

        @Test(arguments: [(2, 7), (3, 4), (4, 3), (7, 2), (8, 1), (9, 1), (500, 1)])
        func theLibraryIsReadWholeInPages(of size: Int, pages: Int) async throws {
            _ = try await makeEngine(pageSize: size)
            #expect(Set(try rows().map(\.name)) == Set(FakeTerminatorServer.sampleExercises.map(\.fields.name)))
            #expect(asked("GET exercises") == pages)  // each but the first begins with the last before it
            #expect(try rows().allSatisfy { $0.syncState == .synced && $0.serverData == nil })
            for item in FakeTerminatorServer.sampleExercises { #expect(try row(item.fields.name)?.fields == item.fields) }
        }

        @Test func anOrdinarySyncDoesntReadThem() async throws {
            let engine = try await makeEngine(read: false)
            await engine.sync()
            #expect(asked("GET exercises") == 0)
            #expect(try rows().isEmpty)
        }

        @Test func theLibraryIsReadAgainOnlyForANewServerVersion() async throws {
            let engine = try await makeEngine(pageSize: 3)
            #expect(asked("GET exercises") == 4)
            try await engine.refreshExercises()
            #expect(asked("GET exercises") == 6)  // the user's own, and those they changed
            server.withState {
                $0.serverVersion = "0.92.0"
                $0.exercises.library.removeAll { $0.fields.name == "Plank" }
            }
            try await engine.refreshExercises()
            #expect(try rows().count == 7)
            #expect(try row("Plank") == nil)
        }

        @Test func whatChangedOnTheWebComesWithARefresh() async throws {
            let engine = try await makeEngine()
            addOnTheWeb("Sled push")
            let squat = try onServer("Barbell Squat")
            var changed = squat
            changed.source = "customized"
            changed.fields.cues = ["Seat at 4"]
            server.withState { [changed] in $0.exercises.theirs[squat.id] = changed }
            try await engine.refreshExercises()
            #expect(try row("Sled push")?.source == "own")
            #expect(try row("Barbell Squat")?.source == "customized")
            #expect(try row("Barbell Squat")?.fields.cues == ["Seat at 4"])

            server.withState { $0.exercises.theirs = [:] }  // deleted, and undone, on the web
            try await engine.refreshExercises()
            #expect(try row("Sled push") == nil)
            #expect(try row("Barbell Squat")?.source == "library")
            #expect(try row("Barbell Squat")?.fields == squat.fields)
        }

        @Test func offlineItSaysSoAndKeepsWhatsThere() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            await #expect(throws: APIError.self) { try await engine.refreshExercises() }
            #expect(try rows().count == 8)
            server.isOffline = false
            try await engine.refreshExercises()
        }

        @Test func aReadThatFailsIsReportedAndDoesntStopTheSync() async throws {
            let engine = try await makeEngine(read: false)
            server.withState { $0.failingRoutes["GET exercises"] = 503 }
            await #expect(throws: APIError.self) { try await engine.refreshExercises() }
            #expect(await engine.sync().outcome == .succeeded)
            #expect(try rows().isEmpty)
            server.withState { $0.failingRoutes = [:] }
            try await engine.refreshExercises()
            #expect(try rows().count == 8)
        }

        /// What's done on the web between two pages, to the user's own two (first in the list).
        enum Move: CaseIterable {
            case oneDeleted
            /// As many as before, so no count shows it.
            case oneDeletedAndOneAdded
            /// And the last of the page read is in the same place, by a new name: one of the
            /// library's has gone past it.
            case theLastReadRenamedToo
        }

        @Test(arguments: Move.allCases, [2, 3, 4]) func aListThatMovesWhileItsReadIsReadAgain(move: Move, size: Int) async throws {
            let (first, second) = (addOnTheWeb("Aaa"), addOnTheWeb("Aab"))
            server.withState { state in
                state.exercises.afterPage = { exercises in
                    exercises.afterPage = nil  // once
                    exercises.theirs[first] = nil
                    if move == .oneDeleted { return }
                    let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Zzz"))
                    exercises.theirs[added.id] = added
                    if move == .theLastReadRenamedToo { exercises.theirs[second]?.fields.name = "Bb" }
                }
            }
            _ = try await makeEngine(pageSize: size)
            let expected = server.withState { $0.exercises.all.map(\.fields.name) }
            #expect(try rows().map(\.name).sorted() == expected.sorted())
        }

        @Test func aListThatNeverHoldsStillIsGivenUpAndKeepsWhatsThere() async throws {
            let engine = try await makeEngine(pageSize: 4)
            server.withState { state in
                state.serverVersion = "0.92.0"
                state.exercises.afterPage = { exercises in
                    let added = ExerciseDTO(id: UUID(), kind: "exercise", source: "own", fields: ExerciseFields(name: "Aaa"))
                    exercises.theirs[added.id] = added
                }
            }
            let before = asked("GET exercises")
            await #expect(throws: APIError.self) { try await engine.refreshExercises() }
            #expect(asked("GET exercises") == before + 6)  // two pages, three times
            #expect(try rows().count == 8)
            #expect(try await engine.store.exerciseLibraryVersion() != "0.92.0")
        }

        @Test func loggingOutForgetsThem() async throws {
            let engine = try await makeEngine()
            await engine.cancelSyncs()
            try await engine.store.wipe()
            #expect(try rows().isEmpty)
            #expect(try await engine.store.exerciseLibraryVersion() == nil)
        }

        // MARK: Adding

        @Test func oneAddedOfflineIsSentLater() async throws {
            let engine = try await makeEngine()
            server.isOffline = true
            var fields = ExerciseFields(name: "  Sled   push ")
            fields.muscles = ["glutes"]
            let id = try await engine.addExercise(kind: "exercise", fields)
            #expect(try row("Sled push")?.syncState == .pendingCreate)
            #expect(try row("Sled push")?.source == "own")
            server.isOffline = false
            await engine.sync()
            let sent = try #require(try row("Sled push"))
            #expect(sent.syncState == .synced && sent.localID == id)
            #expect(try onServer("Sled push").id == sent.remoteID)
            #expect(try onServer("Sled push").fields.muscles == ["glutes"])
        }

        /// The add stored and its answer lost, then sent again: one copy, here and there.
        @Test(arguments: [false, true]) func anAddSentTwiceIsStoredOnce(readBetween: Bool) async throws {
            let engine = try await makeEngine()
            let id = try await engine.store.addExercise(kind: "pose", ExerciseFields(name: "My pose"))
            _ = try await api.send(API.addExercise(kind: "pose", ExerciseFields(name: "My pose"), clientID: id))
            if readBetween {
                let stored = server.withState { Array($0.exercises.theirs.values) }
                _ = try await engine.store.applyOwnExercises(stored)
                #expect(try row("My pose")?.syncState == .pendingCreate)
            }
            await engine.sync()
            try await engine.refreshExercises()
            #expect(server.withState { $0.exercises.theirs.count } == 1)
            #expect(try rows().count { $0.name == "My pose" } == 1)
            #expect(try row("My pose")?.syncState == .synced)
        }

        /// Save tapped twice, before or after the first was sent.
        @Test(arguments: [false, true]) func oneSavedTwiceIsAddedOnce(sentBetween: Bool) async throws {
            let engine = try await makeEngine()
            let id = UUID()
            try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"), localID: id)
            if sentBetween { await engine.sync() }
            try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"), localID: id)
            #expect(try queued() == (sentBetween ? 0 : 1))
            await engine.sync()
            #expect(try rows().count { $0.name == "Mine" } == 1)
            #expect(server.withState { $0.exercises.theirs.count } == 1)
        }

        @Test func aRefusedAddGoesWithItsChanges() async throws {
            let engine = try await makeEngine()
            server.withState { $0.failingRoutes["POST exercises"] = 422 }
            server.isOffline = true
            try await engine.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
            try await edit(engine, try #require(try row("Mine"))) { $0.cues = ["Slow"] }
            server.isOffline = false
            await engine.sync()
            #expect(try row("Mine") == nil)
            #expect(try queued() == 0)
            #expect(try issues().count == 1)
            #expect(try issues().first?.hasPrefix("Couldn't add an exercise") == true)
        }

        @Test func oneOverTheServersLimitIsRefusedBeforeItsQueued() async throws {
            for number in 0..<(ExerciseRules.maxPerUser - 1) { addOnTheWeb("Mine \(number)") }
            let engine = try await makeEngine()
            server.isOffline = true
            try await engine.addExercise(kind: "exercise", ExerciseFields(name: "The last"))
            await #expect(throws: ExerciseRules.Problem.tooMany) {
                try await engine.addExercise(kind: "exercise", ExerciseFields(name: "One more"))
            }
            let plank = try #require(try row("Plank"))
            await #expect(throws: ExerciseRules.Problem.tooMany) { try await edit(engine, plank) { $0.holdSeconds = 60 } }
            // One already theirs can still be changed.
            try await edit(engine, try #require(try row("The last"))) { $0.level = "expert" }
            #expect(try queued() == 2)
        }

        // MARK: Changing

        @Test func aLibraryOneChangedOfflineBecomesTheirsAndSendsOnlyWhatChanged() async throws {
            let engine = try await makeEngine()
            let plank = try #require(try row("Plank"))
            server.isOffline = true
            try await edit(engine, plank) { $0.holdSeconds = 60 }
            try await edit(engine, try #require(try row("Plank"))) { $0.equipment = nil }
            #expect(try row("Plank")?.source == "customized")
            #expect(try row("Plank")?.syncState == .pendingUpdate)
            #expect(try queued() == 1)  // both, as one
            // Changed on the web meanwhile: a field not edited here stays as it's there.
            var web = try onServer("Plank")
            web.source = "customized"
            web.fields.cues = ["From the web"]
            server.withState { [web] in $0.exercises.theirs[web.id] = web }
            server.isOffline = false
            await engine.sync()
            let sent = try #require(theirs(plank.localID))
            #expect(sent.fields.holdSeconds == 60 && sent.fields.equipment == nil)
            #expect(sent.fields.cues == ["From the web"])
            #expect(try row("Plank")?.fields == sent.fields)
            #expect(try row("Plank")?.syncState == .synced)
        }

        @Test func aPullKeepsAChangeStillWaiting() async throws {
            let engine = try await makeEngine()
            let plank = try #require(try row("Plank"))
            try await engine.store.updateExercise(plank.localID, from: plank.fields, to: {
                var fields = plank.fields
                fields.holdSeconds = 90
                return fields
            }())
            _ = try await engine.store.applyOwnExercises([])
            try await engine.store.applyExerciseLibrary(FakeTerminatorServer.sampleExercises, version: "0.92.0")
            #expect(try row("Plank")?.fields.holdSeconds == 90)
            #expect(try row("Plank")?.syncState == .pendingUpdate)
        }

        @Test func aRefusedChangeIsUndoneAtOnce() async throws {
            let engine = try await makeEngine()
            let before = try #require(try row("Plank")).fields
            server.withState { $0.failingRoutes["PATCH exercises/"] = 422 }
            server.isOffline = true
            try await edit(engine, try #require(try row("Plank"))) { $0.name = "My plank" }
            #expect(try row("My plank") != nil)
            server.isOffline = false
            await engine.sync(pull: false)
            #expect(try row("Plank")?.fields == before)
            #expect(try row("Plank")?.source == "library")
            #expect(try row("Plank")?.syncState == .synced)
            let issue = try #require(try issues().first)
            #expect(issue.hasPrefix("Couldn't change an exercise") && !issue.contains("plank"))
        }

        @Test func aChangeToOneDeletedOnTheWebRemovesIt() async throws {
            let id = addOnTheWeb("Mine")
            let engine = try await makeEngine()
            server.withState { $0.exercises.theirs[id] = nil }
            try await edit(engine, try #require(try row("Mine"))) { $0.level = "expert" }
            await engine.sync()
            #expect(try row("Mine") == nil)
            #expect(try queued() == 0)
        }

        @Test func savingItUnchangedQueuesNothing() async throws {
            let engine = try await makeEngine()
            try await edit(engine, try #require(try row("Plank"))) { $0.name = " Plank  " }
            #expect(try queued() == 0)
            #expect(try row("Plank")?.source == "library")
        }

        /// Changed again while the first change is being sent: both arrive, the newer last.
        @Test func aChangeMadeWhileOneIsBeingSentFollowsIt() async throws {
            let engine = try await makeEngine()
            server.gate.hold("PATCH exercises/")
            try await edit(engine, try #require(try row("Plank"))) { $0.holdSeconds = 60 }
            let sending = Task { await engine.sync(pull: false) }
            await server.gate.arrival(of: "PATCH exercises/")
            try await edit(engine, try #require(try row("Plank"))) { $0.level = "expert" }
            #expect(try queued() == 2)
            server.gate.release("PATCH exercises/")
            _ = await sending.value
            await engine.sync()
            let plank = try onServer("Plank")
            #expect(plank.fields.holdSeconds == 60 && plank.fields.level == "expert")
            #expect(try row("Plank")?.fields == plank.fields)
            #expect(try row("Plank")?.syncState == .synced)
        }

        // MARK: Deleting and undoing

        @Test func oneOfTheirsIsHiddenAtOnceAndDeletedLater() async throws {
            let id = addOnTheWeb("Mine")
            let engine = try await makeEngine()
            server.isOffline = true
            try await engine.deleteExercise(id)
            #expect(try ModelContext(container).fetch(FetchDescriptor(predicate: CachedExercise.visible)).count == 8)
            server.isOffline = false
            await engine.sync()
            #expect(theirs(id) == nil)
            #expect(try row("Mine") == nil)
        }

        @Test func oneNeverSentJustGoes() async throws {
            let engine = try await makeEngine()
            let id = try await engine.store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
            try await engine.store.deleteExercise(id)
            #expect(try row("Mine") == nil)
            #expect(try queued() == 0)
        }

        @Test func oneDeletedWhileItsAddIsBeingSentIsDeletedThereToo() async throws {
            let engine = try await makeEngine()
            server.gate.hold("POST exercises")
            let id = try await engine.addExercise(kind: "exercise", ExerciseFields(name: "Mine"))
            await server.gate.arrival(of: "POST exercises")
            try await engine.deleteExercise(id)
            server.gate.release("POST exercises")
            await engine.sync()
            #expect(server.withState { $0.exercises.theirs.isEmpty })
            #expect(try row("Mine") == nil)
        }

        @Test func aLibraryOneAsItCameCantBeDeleted() async throws {
            let engine = try await makeEngine()
            try await engine.deleteExercise(try #require(try row("Plank")).localID)
            #expect(try queued() == 0)
            #expect(try row("Plank")?.syncState == .synced)
        }

        @Test func undoingShowsTheLibrarysAtOnceOffline() async throws {
            let engine = try await makeEngine()
            let plank = try #require(try row("Plank"))
            try await edit(engine, plank) { $0.name = "My plank" }
            await engine.sync()
            #expect(theirs(plank.localID) != nil)
            server.isOffline = true
            try await engine.deleteExercise(plank.localID)
            #expect(try row("Plank")?.source == "library")
            #expect(try row("Plank")?.fields == plank.fields)
            // Changed again before it's sent: from the library's, after the undoing.
            try await edit(engine, try #require(try row("Plank"))) { $0.holdSeconds = 45 }
            server.isOffline = false
            await engine.sync()
            #expect(theirs(plank.localID)?.fields.holdSeconds == 45)
            #expect(theirs(plank.localID)?.fields.name == "Plank")
            #expect(try row("Plank")?.syncState == .synced)
        }

        /// Changed on the web before the library was read here: what it goes back to isn't known
        /// until it's undone.
        @Test func undoingOneWhoseLibraryVersionIsntCachedWaitsForTheServer() async throws {
            var web = try onServer("Plank")
            let original = web
            web.source = "customized"
            web.fields.name = "Web plank"
            server.withState { [web] in $0.exercises.theirs[web.id] = web }
            let engine = try await makeEngine()
            server.isOffline = true
            try await engine.deleteExercise(web.id)
            let waiting = try #require(try row("Web plank"))
            #expect(waiting.syncState == .pendingUpdate)
            await #expect(throws: ExerciseRules.Problem.beingUndone) { try await edit(engine, waiting) { $0.level = "expert" } }
            server.isOffline = false
            await engine.sync()
            #expect(try row("Plank")?.fields == original.fields)
            #expect(try row("Plank")?.source == "library")
            #expect(try row("Plank")?.syncState == .synced)
        }

        @Test(arguments: [true, false]) func aRefusedDeleteBringsItBack(theirOwn: Bool) async throws {
            let engine = try await makeEngine()
            let id: UUID
            if theirOwn {
                id = addOnTheWeb("Mine")
                try await engine.refreshExercises()
            } else {
                let plank = try #require(try row("Plank"))
                try await edit(engine, plank) { $0.name = "Mine" }
                await engine.sync()
                id = plank.localID
            }
            server.withState { $0.failingRoutes["DELETE exercises/"] = 403 }
            server.isOffline = true
            try await engine.deleteExercise(id)
            server.isOffline = false
            await engine.sync()
            #expect(try row("Mine")?.syncState == .synced)
            #expect(try row("Mine")?.source == (theirOwn ? "own" : "customized"))
            #expect(try issues().count == 1)
        }

        // MARK: The store

        @Test func aVersion17StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let change = OutboxOperation.renameActivity(activityID: UUID(), name: "Mine", onStrava: false)
            do {
                let schema = Schema(versionedSchema: SchemaV17.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: change))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation == change)
            #expect(try migrated.fetch(FetchDescriptor<CachedExercise>()).isEmpty)
        }
    }
}
