import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Check-ins from `GET /changes` (the server's 0.66.0): added and deleted ones come in the
/// answer, so no injury's check-ins are fetched again.
extension StoreSuites.ProfileSyncTests {
    private func newCheckIn(pain: Int, daysAgo: Double = 0, clientID: String? = nil) -> CheckInDTO {
        CheckInDTO(
            id: UUID(), checkedOn: DayKey(date: .now - 86400 * daysAgo), pain: pain, feeling: nil, note: nil,
            createdAt: .now, clientID: clientID
        )
    }

    @Test func checkInsComeInTheChangesWithoutFetchingEachInjury() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        // On the web: a check-in on the calf, and its old one deleted; one on the ankle, which
        // is over (none of its check-ins were cached).
        server.withState { state in
            state.injuries[0].checkIns = [newCheckIn(pain: 5)]
            state.injuries[1].checkIns = [newCheckIn(pain: 1, daysAgo: 95)]
        }
        let before = server.requests.count
        await engine.sync()
        let sent = server.requests.dropFirst(before)
        #expect(!sent.contains { $0.hasPrefix("GET injuries/") })
        #expect(!sent.contains("GET injuries"))
        #expect(try checkIns(of: try injury("Sore calf")).map(\.pain) == [5])
        #expect(try checkIns(of: try injury("Sprained ankle")).map(\.pain) == [1])
    }

    @Test func anInjuryDeletedElsewhereTakesItsCheckInsWithIt() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let calf = try #require(try injury("Sore calf"))
        let calfID = calf.localID
        #expect(try !checkIns(of: calf).isEmpty)
        // Deleted with the injury, so not listed in `deleted.check_ins`.
        server.withState { $0.injuries.removeAll { $0.name == "Sore calf" } }
        await engine.sync()
        #expect(try injury("Sore calf") == nil)
        #expect(try fetch(CachedCheckIn.self).filter { $0.injuryLocalID == calfID }.isEmpty)
    }

    @Test func aCheckInSentTwiceIsStoredOnce() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let calf = try #require(try injury("Sore calf"))
        let remoteID = try #require(calf.remoteID)
        let count = try checkIns(of: calf).count
        // The cursor's look-back: one change may come in two answers.
        let change = CheckInChangeDTO(injuryID: remoteID, checkIn: newCheckIn(pain: 6))
        try await engine.store.applyCheckInChanges([change])
        try await engine.store.applyCheckInChanges([change])
        #expect(try checkIns(of: calf).count == count + 1)
    }

    @Test func aCheckInAddedHereWhoseAnswerWasLostIsntMadeTwice() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let calf = try #require(try injury("Sore calf"))
        let remoteID = try #require(calf.remoteID)
        let count = try checkIns(of: calf).count
        let localID = try await engine.store.checkIn(calf.localID, CheckInFields(checkedOn: today, pain: 3))
        // Stored on the server with its answer lost, then sent back in the changes.
        let stored = newCheckIn(pain: 3, clientID: localID.uuidString)
        try await engine.store.applyCheckInChanges([CheckInChangeDTO(injuryID: remoteID, checkIn: stored)])
        let rows = try checkIns(of: calf)
        #expect(rows.count == count + 1)
        #expect(rows.first { $0.localID == localID }?.remoteID == stored.id)
    }

    @Test func aCheckInOfAnInjuryNotCachedIsSkipped() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let count = try fetch(CachedCheckIn.self).count
        try await engine.store.applyCheckInChanges([CheckInChangeDTO(injuryID: UUID(), checkIn: newCheckIn(pain: 2))])
        #expect(try fetch(CachedCheckIn.self).count == count)
    }

    /// Save tapped twice, before or after the first was sent: a check-in, and an injury. The
    /// second doesn't change the first, even with something else typed.
    @Test(arguments: [false, true]) func oneSavedTwiceIsAddedOnce(sentBetween: Bool) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let calf = try #require(try injury("Sore calf"))
        let count = try checkIns(of: calf).count
        let stored = server.withState { $0.injuries.count }
        let (checkInID, injuryID) = (UUID(), UUID())
        server.isOffline = !sentBetween
        for pain in [3, 9] {
            try await engine.checkIn(calf.localID, CheckInFields(checkedOn: today, pain: pain), localID: checkInID)
            try await engine.addInjury(InjuryFields(name: "Knee \(pain)", startedOn: today), localID: injuryID)
            await engine.sync()
        }
        #expect(try fetch(PendingOperation.self).count == (sentBetween ? 0 : 2))
        server.isOffline = false
        await engine.sync()
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(try checkIns(of: calf).count == count + 1)
        #expect(try checkIns(of: calf).filter { $0.localID == checkInID }.map(\.pain) == [3])
        #expect(try fetch(CachedInjury.self).filter { $0.name.hasPrefix("Knee") }.map(\.name) == ["Knee 3"])
        server.withState {
            #expect($0.injuries.count == stored + 1)
            #expect($0.injuries.first { $0.name == "Sore calf" }?.checkIns?.count == count + 1)
        }
    }

    /// Two on one day are two when they're saved from two forms.
    @Test func twoCheckInsAlikeFromTwoFormsAreBothKept() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let calf = try #require(try injury("Sore calf"))
        let count = try checkIns(of: calf).count
        for _ in 0..<2 { try await engine.checkIn(calf.localID, CheckInFields(checkedOn: today, pain: 3)) }
        await engine.sync()
        #expect(try checkIns(of: calf).count == count + 2)
    }
}
