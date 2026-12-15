import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Gear, injuries and check-ins in the cache and the outbox, against the fake server.
    /// Serialized, as every suite that makes stores.
    @Suite("Gear, injuries and check-ins offline", .serialized)
    struct ProfileSyncTests {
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

        func fetch<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] {
            try ModelContext(container).fetch(FetchDescriptor<Model>())
        }

        func gear(_ id: String) throws -> CachedGear? { try fetch(CachedGear.self).first { $0.gearID == id } }
        func injury(_ name: String) throws -> CachedInjury? { try fetch(CachedInjury.self).first { $0.name == name } }
        func checkIns(of injury: CachedInjury?) throws -> [CachedCheckIn] {
            try fetch(CachedCheckIn.self).filter { $0.injuryLocalID == injury?.localID }
        }

        var today: DayKey { DayKey(date: .now) }

        // MARK: Pulls

        @Test func gearAndInjuriesArePulledWithTheCurrentInjuriesCheckIns() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            #expect(try fetch(CachedGear.self).count == 4)
            #expect(try gear("g1001")?.isDefault == true)
            #expect(try gear("g1003")?.active == false)
            #expect(try gear("g1002")?.distanceMeters == 86_100)
            let calf = try #require(try injury("Sore calf"))
            #expect(calf.isCurrent && calf.place == "Calf (left)")
            #expect(try checkIns(of: calf).map(\.pain) == [3])
            #expect(try injury("Sprained ankle")?.isCurrent == false)
            // The ankle has no check-ins, so it isn't asked for one at a time; the current calf is.
            let asked = server.requests.filter { $0.hasPrefix("GET injuries/") }
            #expect(asked.count == 1)

            // A check-in added on the server reaches the cache at the next pull.
            server.withState {
                let index = $0.injuries.firstIndex { $0.name == "Sore calf" } ?? 0
                let added = CheckInDTO(id: UUID(), checkedOn: DayKey(date: .now), pain: 1, feeling: .better, note: nil, createdAt: .now)
                $0.injuries[index].checkIns?.insert(added, at: 0)
            }
            await engine.sync()
            #expect(try checkIns(of: calf).compactMap(\.pain).sorted() == [1, 3])
        }

        @Test func deletionsOnTheServerReachTheCache() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState {
                $0.gear.removeAll { $0.id == "g1003" }
                $0.injuries.removeAll { $0.name == "Sore calf" }
            }
            await engine.sync()
            #expect(try gear("g1003") == nil)
            #expect(try injury("Sore calf") == nil)
            #expect(try fetch(CachedCheckIn.self).isEmpty)  // its check-ins went with it
        }

        // MARK: Gear

        @Test func aNewDefaultShowsAtOnceOfflineAndIsSentLater() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            try await engine.changeGear("g1002", .localDefault(true))
            try await engine.changeGear("g1001", .active(false))
            #expect(try gear("g1002")?.isDefault == true)
            #expect(try gear("g1001")?.isDefault == false)  // one default of a kind
            #expect(try gear("g1001")?.active == false)
            #expect(try gear("b2001")?.isDefault == true)  // other kinds keep theirs
            #expect(try gear("g1002")?.syncState == .pendingUpdate)

            server.isOffline = false
            await engine.sync()
            #expect(try gear("g1002")?.isDefault == true)
            #expect(try gear("g1002")?.syncState == .synced)
            let onServer = server.withState { $0.gear }
            #expect(onServer.first { $0.id == "g1002" }?.isDefault == true)
            #expect(onServer.first { $0.id == "g1001" }?.isActive == false)
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        @Test func aGearSettingTheServerRefusesIsUndoneByThePull() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["PATCH gear/"] = 422 }
            try await engine.changeGear("g1002", .running(false))
            #expect(try gear("g1002")?.running == false)
            await engine.sync()
            #expect(try gear("g1002")?.running == true)
            #expect(try fetch(SyncIssue.self).map(\.message).first?.hasPrefix("Couldn't change your gear") == true)
        }

        @Test func aPullKeepsAGearSettingStillWaiting() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["PATCH gear/"] = 503 }  // may pass: kept for next time
            try await engine.changeGear("g1002", .localDefault(true))
            await engine.sync()
            #expect(try gear("g1002")?.isDefault == true)
            #expect(try gear("g1001")?.isDefault == false)
            #expect(try fetch(PendingOperation.self).count == 1)
        }

        // MARK: Injuries and check-ins

        @Test func anInjuryAndACheckInAddedOfflineAreSentInOrder() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            let store = engine.store
            let id = try await store.addInjury(InjuryFields(name: "  Shin splints ", bodyPart: "Shin", startedOn: today))
            try await store.checkIn(id, CheckInFields(checkedOn: today, pain: 5, feeling: .worse))
            // A change before it's ever sent is queued after its add, which keeps what it first sent.
            try await store.updateInjury(id, InjuryFields(name: "Shin splints", bodyPart: "Shin", side: .both, startedOn: today))
            let made = try #require(try injury("Shin splints"))  // tidied
            #expect(made.syncState == .pendingCreate && made.side == .both)
            let queued = try await store.pendingOperations().map(\.operation)
            #expect(queued.first == .addInjury(localID: id, fields: InjuryFields(name: "Shin splints", bodyPart: "Shin", startedOn: today)))
            #expect(queued.count == 3)

            server.isOffline = false
            await engine.sync()
            let onServer = try #require(server.withState { $0.injuries.first { $0.name == "Shin splints" } })
            #expect(onServer.side == .both)
            #expect(onServer.checkIns?.map(\.pain) == [5])
            #expect(try injury("Shin splints")?.remoteID == onServer.id)
            #expect(try injury("Shin splints")?.syncState == .synced)
            #expect(try checkIns(of: injury("Shin splints")).first?.syncState == .synced)
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        @Test func aCheckInMadeWhileItsInjuryIsBeingAddedWaitsForIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.gate.hold("POST injuries")
            let id = try await engine.addInjury(InjuryFields(name: "Tight hamstring", startedOn: today))
            await server.gate.arrival(of: "POST injuries")  // being sent
            try await engine.checkIn(id, CheckInFields(checkedOn: today, note: "Stretched"))
            try await engine.updateInjury(id, InjuryFields(name: "Tight hamstring", bodyPart: "Hamstring", startedOn: today))
            server.gate.release("POST injuries")
            await engine.sync()
            await engine.sync()
            let onServer = try #require(server.withState { $0.injuries.first { $0.name == "Tight hamstring" } })
            #expect(onServer.checkIns?.first?.note == "Stretched")
            #expect(onServer.bodyPart == "Hamstring")  // sent beside the add, after it
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        @Test func anInjuryTheServerRefusesGoesWithItsCheckIns() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.withState { $0.failingRoutes["POST injuries"] = 422 }
            server.isOffline = true
            let id = try await engine.addInjury(InjuryFields(name: "Private thing", startedOn: today))
            try await engine.checkIn(id, CheckInFields(checkedOn: today, pain: 2))
            server.isOffline = false
            await engine.sync()
            #expect(try injury("Private thing") == nil)
            #expect(try fetch(CachedCheckIn.self).count == 1)  // only the calf's
            #expect(try fetch(PendingOperation.self).isEmpty)
            let message = try #require(try fetch(SyncIssue.self).first?.message)
            #expect(message.hasPrefix("Couldn't add an injury"))
            #expect(!message.contains("Private thing"))  // health information stays out
        }

        @Test func aRefusedCheckInIsTakenBackAndARefusedChangeIsUndoneByThePull() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let calf = try #require(try injury("Sore calf"))
            server.withState {
                $0.failingRoutes["POST injuries/"] = 422
                $0.failingRoutes["PATCH injuries/"] = 422
            }
            try await engine.checkIn(calf.localID, CheckInFields(checkedOn: today, pain: 9))
            var renamed = calf.fields
            renamed.name = "Calf strain"
            try await engine.updateInjury(calf.localID, renamed)
            #expect(try injury("Calf strain") != nil)
            await engine.sync()
            #expect(try checkIns(of: injury("Sore calf")).map(\.pain) == [3])
            #expect(try injury("Sore calf")?.syncState == .synced)
            #expect(try fetch(SyncIssue.self).count == 2)
        }

        @Test func anInjuryNeverSentIsDeletedHereAlone() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            server.isOffline = true
            // On the store, so no sync is trying to send the add when it's deleted.
            let id = try await engine.store.addInjury(InjuryFields(name: "Blister", startedOn: today))
            try await engine.store.checkIn(id, CheckInFields(checkedOn: today, pain: 1))
            try await engine.store.deleteInjury(id)
            #expect(try injury("Blister") == nil)
            #expect(try fetch(PendingOperation.self).isEmpty)
            server.isOffline = false
            await engine.sync()
            #expect(!server.requests.contains { $0.hasPrefix("POST injuries") || $0.hasPrefix("DELETE injuries") })
        }

        @Test func deletingAnInjuryAndACheckInOfflineHidesThemUntilTheServerHasIt() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let calf = try #require(try injury("Sore calf"))
            let checkIn = try #require(try checkIns(of: calf).first)
            let ankle = try #require(try injury("Sprained ankle"))
            server.isOffline = true
            try await engine.deleteCheckIn(checkIn.localID)
            try await engine.deleteInjury(ankle.localID)
            #expect(try checkIns(of: calf).first?.syncState == .pendingDelete)
            #expect(try injury("Sprained ankle")?.syncState == .pendingDelete)
            let visible = try ModelContext(container).fetch(FetchDescriptor(predicate: CachedInjury.visible))
            #expect(visible.map(\.name) == ["Sore calf"])

            server.isOffline = false
            await engine.sync()
            #expect(try injury("Sprained ankle") == nil)
            #expect(try checkIns(of: calf).isEmpty)
            #expect(server.withState { $0.injuries.map(\.name) } == ["Sore calf"])
            #expect(server.withState { $0.injuries.first?.checkIns?.isEmpty } == true)
        }

        @Test func aRefusedDeleteShowsItAgain() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let ankle = try #require(try injury("Sprained ankle"))
            server.withState { $0.failingRoutes["DELETE injuries/"] = 403 }
            try await engine.deleteInjury(ankle.localID)
            await engine.sync()
            #expect(try injury("Sprained ankle")?.syncState == .synced)
            #expect(try fetch(SyncIssue.self).first?.message.hasPrefix("Couldn't delete an injury") == true)
        }

        @Test func aPullKeepsAnInjuryChangeStillWaiting() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let calf = try #require(try injury("Sore calf"))
            server.withState { $0.failingRoutes["PATCH injuries/"] = 503 }
            var over = calf.fields
            over.endedOn = today
            try await engine.updateInjury(calf.localID, over)
            await engine.sync()
            #expect(try injury("Sore calf")?.isCurrent == false)
            #expect(try injury("Sore calf")?.syncState == .pendingUpdate)
        }

        @Test func whatTheServerWouldRefuseIsntQueued() async throws {
            let engine = try await makeEngine()
            await engine.sync()
            let calf = try #require(try injury("Sore calf"))
            let started = try #require(calf.startDay)
            await #expect(throws: InjuryRules.Problem.self) {
                try await engine.addInjury(InjuryFields(name: "   ", startedOn: started))
            }
            await #expect(throws: InjuryRules.Problem.self) {
                try await engine.checkIn(calf.localID, CheckInFields(checkedOn: today))  // nothing said
            }
            await #expect(throws: InjuryRules.Problem.self) {  // can't start after its first check-in
                var later = calf.fields
                later.startedOn = today
                try await engine.updateInjury(calf.localID, later)
            }
            #expect(try fetch(PendingOperation.self).isEmpty)
        }

        // MARK: Migration

        @Test func aVersion4StoreOnDiskMigratesAndKeepsItsQueuedChanges() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Terminator.store")
            let id = UUID()
            do {
                let schema = Schema(versionedSchema: SchemaV4.self)
                let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
                let context = ModelContext(old)
                context.insert(try PendingOperation(operation: .renameActivity(activityID: id, name: "Mine", onStrava: false)))
                try context.save()
            }
            let migrated = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try migrated.fetch(FetchDescriptor<PendingOperation>()).first?.operation
                == .renameActivity(activityID: id, name: "Mine", onStrava: false))
            #expect(try migrated.fetch(FetchDescriptor<CachedInjury>()).isEmpty)
            #expect(try migrated.fetch(FetchDescriptor<CachedGear>()).isEmpty)
        }
    }
}

/// Sync's edge cases found in review: races with a send, refusals, lost answers.
extension StoreSuites.ProfileSyncTests {
    @Test func anEditedInjuryWhoseAddsAnswerWasLostIsntMadeTwice() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let first = InjuryFields(name: "Shin splints", startedOn: today)
        let id = try await store.addInjury(first)
        // An earlier try reached the server with its answer lost; then it was edited here.
        let made = UUID()
        server.withState {
            $0.injuries.append(InjuryDTO(id: made, fields: first, createdAt: .now, checkIns: [], clientID: id.uuidString))
        }
        try await store.updateInjury(id, InjuryFields(name: "Shin splints", side: .left, startedOn: today))
        await engine.sync()
        #expect(server.withState { $0.injuries.count(where: { $0.name == "Shin splints" }) } == 1)
        #expect(server.withState { $0.injuries.first { $0.id == made }?.side } == .left)  // the edit, on that one
        #expect(try injury("Shin splints")?.remoteID == made)
        #expect(try injury("Shin splints")?.syncState == .synced)
    }

    @Test func aRefusedDeleteTakesBackWhatWasDroppedWithIt() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let calf = try #require(try injury("Sore calf"))
        let old = try #require(try checkIns(of: calf).first)
        // On the store, so no sync is sending the new check-in when the injury is deleted.
        try await engine.store.checkIn(calf.localID, CheckInFields(checkedOn: today, pain: 4))
        try await engine.store.deleteCheckIn(old.localID)
        try await engine.store.deleteInjury(calf.localID)
        server.withState { $0.failingRoutes["DELETE injuries/"] = 403 }
        server.isOffline = false
        await engine.sync()
        #expect(try injury("Sore calf")?.syncState == .synced)
        let left = try checkIns(of: calf)
        #expect(left.map(\.localID) == [old.localID])  // the new one went, the deleted one is back
        #expect(left.first?.syncState == .synced)
        #expect(try fetch(PendingOperation.self).isEmpty)
    }

    @Test func aRefusedChangeKeepsANewerOneWaiting() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let calf = try #require(try injury("Sore calf"))
        let original = calf.fields
        var first = original
        first.note = "first"
        try await store.updateInjury(calf.localID, first)
        let sending = try #require(try await store.pendingOperations().first)
        _ = try await store.beginSending(sending.id)
        var newer = original
        newer.name = "Calf strain"
        try await store.updateInjury(calf.localID, newer)  // queued beside the one being sent
        try await store.fail(sending.id, message: "no")
        await store.endSending()
        #expect(try injury("Calf strain")?.syncState == .pendingUpdate)
        // A pull before the newer one is sent keeps it on show.
        let dtos = server.withState { state in state.injuries.map { var dto = $0; dto.checkIns = nil; return dto } }
        try await store.applyInjuries(dtos, checkIns: [:])
        #expect(try injury("Calf strain") != nil)
    }

    @Test func aDefaultTakenBackBeforeItsSentGivesTheOldOneBack() async throws {
        // The daily trainers are the user's own default here, not Strava's.
        server.withState { state in
            let index = state.gear.firstIndex { $0.id == "g1001" } ?? 0
            state.gear[index].primary = false
            state.gear[index].localDefault = true
        }
        let engine = try await makeEngine()
        await engine.sync()
        // On the store, so no sync is sending the first while the second replaces it (then both
        // would be sent, and the server would end with no default of the user's own either).
        try await engine.store.changeGear("g1002", .localDefault(true))
        #expect(try gear("g1001")?.isDefault == false)
        try await engine.store.changeGear("g1002", .localDefault(false))  // replaces it
        #expect(try fetch(PendingOperation.self).count == 1)
        #expect(try gear("g1001")?.isDefault == true)
        #expect(try gear("g1002")?.isDefault == false)
    }

    @Test func anAddWhoseAnswerWasLostIsntMadeTwice() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let fields = InjuryFields(name: "Shin splints", startedOn: today)
        let checkIn = CheckInFields(checkedOn: today, pain: 2)
        server.isOffline = true
        let store = engine.store
        let id = try await store.addInjury(fields)
        let checkInID = try await store.checkIn(id, checkIn)
        // As if earlier tries reached the server and their answers were lost: stored with the
        // client ids they sent (their local ids).
        let made = UUID()
        let madeCheckIn = CheckInDTO(
            id: UUID(), checkedOn: today, pain: 2, feeling: nil, note: nil, createdAt: .now, clientID: checkInID.uuidString
        )
        server.withState {
            $0.injuries.append(InjuryDTO(id: made, fields: fields, createdAt: .now, checkIns: [madeCheckIn], clientID: id.uuidString))
        }
        server.isOffline = false
        await engine.sync()
        #expect(server.withState { $0.injuries.count(where: { $0.name == "Shin splints" }) } == 1)
        #expect(server.withState { $0.injuries.first { $0.id == made }?.checkIns?.count } == 1)
        #expect(try injury("Shin splints")?.remoteID == made)
        #expect(try checkIns(of: injury("Shin splints")).map(\.remoteID) == [madeCheckIn.id])
        #expect(try fetch(PendingOperation.self).isEmpty)
    }

    @Test func aPullFindsWhatAnAddWithALostAnswerStored() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let fields = InjuryFields(name: "Shin splints", startedOn: today)
        let id = try await store.addInjury(fields)
        // Stored, its answer lost; the next pull sees it before the add is sent again.
        let made = UUID()
        server.withState { $0.injuries.append(InjuryDTO(id: made, fields: fields, createdAt: .now, checkIns: [], clientID: id.uuidString)) }
        try await store.applyInjuries(try await api.send(API.injuries()), checkIns: [:])
        let rows = try fetch(CachedInjury.self).filter { $0.name == "Shin splints" }
        #expect(rows.count == 1)  // not shown twice
        #expect(rows.first?.remoteID == made && rows.first?.localID == id)
    }

    @Test func aCheckInThatDependsOnAQueuedChangeIsStillSentAfterItWhenItsReplaced() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        func day(_ ago: Double) -> DayKey { DayKey(date: .now - 86400 * ago) }
        server.isOffline = true
        let id = try await store.addInjury(InjuryFields(name: "Shin splints", startedOn: day(2)))
        try await store.updateInjury(id, InjuryFields(name: "Shin splints", startedOn: day(5)))  // started earlier
        try await store.checkIn(id, CheckInFields(checkedOn: day(4), pain: 3))  // only valid with that start
        try await store.updateInjury(id, InjuryFields(name: "Shin splints", side: .left, startedOn: day(5)))
        server.isOffline = false
        await engine.sync()
        let onServer = try #require(server.withState { $0.injuries.first { $0.name == "Shin splints" } })
        #expect(onServer.checkIns?.map(\.pain) == [3])
        #expect(onServer.side == .left && onServer.startedOn == day(5))
        #expect(try fetch(SyncIssue.self).isEmpty)
    }

    @Test func aChangeReplacedWhereItIsIsSentWholeEvenIfTheQueueWasReadBefore() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let calf = try #require(try injury("Sore calf"))
        var first = calf.fields
        first.note = "first"
        try await store.updateInjury(calf.localID, first)
        let read = try #require(try await store.pendingOperations().first)  // a sync reads the queue
        var newer = calf.fields
        newer.note = "newer"
        try await store.updateInjury(calf.localID, newer)  // replaced where it is
        #expect(try await store.beginSending(read.id) == .updateInjury(localID: calf.localID, fields: newer))
        await store.endSending()
    }

    @Test func aChangeReplacedWhereItIsStartsItsTriesAgainAndLeavesNoOlderCopy() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let calf = try #require(try injury("Sore calf"))
        func note(_ text: String) -> InjuryFields {
            var fields = calf.fields
            fields.note = text
            return fields
        }
        try await store.updateInjury(calf.localID, note("first"))
        let first = try #require(try await store.pendingOperations().first)
        _ = try await store.beginSending(first.id)
        try await store.updateInjury(calf.localID, note("second"))  // queued beside the one being sent
        try await store.recordAttempt(first.id, error: "timed out")  // which stays, to try again
        await store.endSending()
        try await store.updateInjury(calf.localID, note("third"))
        let queued = try await store.pendingOperations()
        #expect(queued.map(\.operation) == [.updateInjury(localID: calf.localID, fields: note("third"))])
        #expect(queued.first?.attempts == 0)
    }
}
