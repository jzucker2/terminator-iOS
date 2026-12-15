import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Sync's edge cases found in review: races with a send, refusals, lost answers.
extension StoreSuites.ProfileSyncTests {
    @Test func anInjurysRowWaitsForItsCheckInsToo() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let ankle = try #require(try injury("Sprained ankle"))  // a past one
        let calf = try #require(try injury("Sore calf"))
        #expect(ankle.rowState(checkIns: try checkIns(of: ankle)) == .synced)
        try await engine.store.checkIn(ankle.localID, CheckInFields(checkedOn: today, pain: 1))
        #expect(ankle.syncState == .synced)  // a check-in doesn't change the injury itself
        #expect(ankle.rowState(checkIns: try checkIns(of: ankle)) == .pendingUpdate)
        #expect(calf.rowState(checkIns: try checkIns(of: ankle)) == .synced)  // another's don't count
    }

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
