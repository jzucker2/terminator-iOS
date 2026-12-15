import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Editing activities: part of ``SyncTests`` (the same serialized suite), in a file of its own.
extension StoreSuites.SyncTests {
    private func cachedActivity(_ id: UUID) throws -> CachedActivity {
        try #require(try fetch(CachedActivity.self).first { $0.remoteID == id })
    }

    @Test func aRenameIsTidiedBeforeItsQueuedAndSent() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.renameActivity(activity.id, to: "  Hill   repeats \n", onStrava: false)
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == "Hill repeats")
        await engine.sync()
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
    }

    @Test func aBlankRenameIsRefusedAndChangesNothing() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        let before = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id }).displayName
        for blank in ["", "   ", " \n\t "] {
            await #expect(throws: ActivityNameError.blank) {
                try await engine.renameActivity(activity.id, to: blank, onStrava: true)
            }
        }
        let cached = try #require(try fetch(CachedActivity.self).first { $0.remoteID == activity.id })
        #expect(cached.displayName == before)
        #expect(cached.syncState == .synced)
        #expect(try fetch(PendingOperation.self).isEmpty)
    }

    @Test func anEditOfflineShowsAtOnceAndIsSentLater() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true

        try await engine.editActivity(activity.id, ActivityEdit(sportType: "TrailRun", gearID: "g1002", commute: true))
        let offline = await engine.sync()
        #expect(offline.outcome == .offline)
        let shown = try cachedActivity(activity.id)
        #expect(shown.sportType == "TrailRun")
        #expect(shown.gearID == "g1002")
        #expect(shown.commute == true)
        #expect(shown.syncState == .pendingUpdate)

        server.isOffline = false
        let online = await engine.sync()
        #expect(online.outcome == .succeeded)
        #expect(online.pending == 0)
        let sent = try #require(server.withState { $0.activities.first })
        #expect(sent.sportType == "TrailRun")
        #expect(sent.gearID == "g1002")
        #expect(sent.commute == true)
        #expect(try cachedActivity(activity.id).syncState == .synced)
    }

    @Test func twoEditsOfflineAreMergedAndSentOnce() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true
        try await engine.store.editActivity(activity.id, ActivityEdit(sportType: "TrailRun"))
        try await engine.store.editActivity(activity.id, ActivityEdit(description: "Hills"))
        try await engine.store.editActivity(activity.id, ActivityEdit(sportType: "VirtualRun"))
        #expect(try await engine.store.pendingCount() == 1)

        server.isOffline = false
        await engine.sync()
        #expect(server.requests.filter { $0.hasPrefix("PATCH activities/") }.count == 1)
        let sent = try #require(server.withState { $0.activities.first })
        #expect(sent.sportType == "VirtualRun")
        #expect(sent.description == "Hills")
    }

    @Test func anEditTheServerRefusesIsUndoneAndReported() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        // Removing gear is off on the server (403), and the change is refused for good.
        try await engine.store.editActivity(activity.id, ActivityEdit(removeGear: true))
        #expect(try cachedActivity(activity.id).gearID == nil)

        let report = await engine.sync()
        #expect(report.pending == 0)
        let issue = try #require(try await engine.store.issueMessages().first)
        #expect(issue.hasPrefix("Couldn't change an activity: Removing gear is turned off."))
        let cached = try cachedActivity(activity.id)
        #expect(cached.gearID == "g1001")
        #expect(cached.syncState == .synced)
    }

    @Test func anEditSentKeepsARenameStillQueuedOnShow() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState { $0.failingRoutes = ["POST activities": 503] }  // renames wait; edits go
        try await engine.store.editActivity(activity.id, ActivityEdit(sportType: "TrailRun"))
        try await engine.store.renameActivity(activity.id, to: "Hill repeats", onStrava: false)

        await engine.sync()
        let cached = try cachedActivity(activity.id)
        #expect(cached.sportType == "TrailRun")
        #expect(cached.displayName == "Hill repeats")
        #expect(cached.syncState == .pendingUpdate)
        #expect(try await engine.store.pendingCount() == 1)
    }

    @Test func aPullShowsAnEditQueuedBeforeTheActivityWasCached() async throws {
        let engine = try await makeEngine()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.store.editActivity(activity.id, ActivityEdit(trainer: true))
        try await engine.store.applyActivities(server.withState { $0.activities }, complete: true)
        let cached = try cachedActivity(activity.id)
        #expect(cached.trainer == true)
        #expect(cached.syncState == .pendingUpdate)

        await engine.sync()
        #expect(server.withState { $0.activities.first?.trainer } == true)
        #expect(try cachedActivity(activity.id).syncState == .synced)
    }

    @Test func anEmptyEditQueuesNothing() async throws {
        let engine = try await makeEngine()
        let activity = try #require(server.withState { $0.activities.first })
        try await engine.store.editActivity(activity.id, ActivityEdit())
        #expect(try await engine.store.pendingCount() == 0)
    }

    @Test func aRefusedEditGoesBackOnThePullWhileARenameStillWaits() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let activity = try #require(server.withState { $0.activities.first })
        server.withState { $0.failingRoutes = ["POST activities": 503] }  // the rename waits
        try await engine.store.editActivity(activity.id, ActivityEdit(removeGear: true))  // refused: 403
        try await engine.store.renameActivity(activity.id, to: "Hill repeats", onStrava: false)

        await engine.sync()
        let cached = try cachedActivity(activity.id)
        #expect(cached.gearID == "g1001")  // the server's again
        #expect(cached.displayName == "Hill repeats")  // still waiting, still shown
        #expect(cached.syncState == .pendingUpdate)
    }

    @Test func aChangeMadeWhileAnEditIsBeingSentIsQueuedBesideIt() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let activity = try #require(server.withState { $0.activities.first })
        try await store.editActivity(activity.id, ActivityEdit(gearID: "g9999"))  // not the user's: refused
        let first = try #require(try await store.pendingOperations().first)
        #expect(try await store.beginSending(first.id) != nil)
        // While it's on its way, the user changes something else.
        try await store.editActivity(activity.id, ActivityEdit(trainer: true))
        #expect(try await store.pendingCount() == 2)

        try await store.fail(first.id, message: "That isn't one of your shoes or bikes.")
        await store.endSending()
        #expect(try await store.issueMessages().count == 1)
        let left = try #require(try await store.pendingOperations().first)
        #expect(left.operation == .editActivity(activityID: activity.id, edit: ActivityEdit(trainer: true)))

        await engine.sync()
        #expect(server.withState { $0.activities.first?.trainer } == true)
        #expect(try await store.pendingCount() == 0)
    }

    @Test func anOperationReplacedBeforeItsTurnIsSkipped() async throws {
        let engine = try await makeEngine()
        let store = engine.store
        let activity = try #require(server.withState { $0.activities.first })
        try await store.renameActivity(activity.id, to: "First", onStrava: false)
        let read = try #require(try await store.pendingOperations().first)
        try await store.renameActivity(activity.id, to: "Second", onStrava: false)  // replaces it
        #expect(try await store.beginSending(read.id) == nil)
    }

    @Test func anEditAfterAnInterruptedSendKeepsEveryEarlierChange() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let store = engine.store
        let activity = try #require(server.withState { $0.activities.first })
        try await store.editActivity(activity.id, ActivityEdit(sportType: "TrailRun"))
        let first = try #require(try await store.pendingOperations().first)
        #expect(try await store.beginSending(first.id) != nil)
        try await store.editActivity(activity.id, ActivityEdit(commute: true))  // queued beside it
        // The send fails in a way that may pass, so the first stays queued too.
        try await store.recordAttempt(first.id, error: "The server answered 503.")
        await store.endSending()
        #expect(try await store.pendingCount() == 2)

        try await store.editActivity(activity.id, ActivityEdit(trainer: true))
        let queued = try await store.pendingOperations()
        #expect(queued.map(\.operation) == [.editActivity(
            activityID: activity.id, edit: ActivityEdit(sportType: "TrailRun", commute: true, trainer: true)
        )])
    }
}
