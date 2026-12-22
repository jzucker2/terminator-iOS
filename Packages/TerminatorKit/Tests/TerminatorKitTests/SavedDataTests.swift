import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Freeing up space: what goes, what stays, and that the list and charts read it again whole.
extension StoreSuites.HistoryPagingTests {
    @Test func freeingUpSpaceKeepsWhatAPullBringsAndTheListReadsTheRestAgain() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        #expect(try await engine.olderSavedData().activities == 0)
        while try await engine.loadOlderActivities() {}
        #expect(try cachedNames().count == 7)
        #expect(try await engine.olderSavedData().activities == 3)

        #expect(try await engine.freeUpSpace().activities == 3)
        #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 3"])
        #expect(try await engine.olderSavedData().isEmpty)
        #expect(await engine.olderActivitiesRemain() == nil)  // unknown: the list tries again
        while try await engine.loadOlderActivities() {}
        #expect(try cachedNames() == (0..<7).map { "Run \($0)" })
    }

    /// Where the pages read end, not the oldest cached: one far older can be there on its own.
    @Test func whereOlderActivitiesStartIsWhereThePagesReadEnd() async throws {
        let engine = try await makeEngine()
        #expect(await engine.olderActivitiesStart() == nil)
        await engine.sync()
        let all = server.withState { $0.activities }
        try await engine.store.storeActivity(all[6])  // opened from a link
        func name(at date: Date?) -> String? {
            all.first { abs(($0.startDate ?? .distantPast).timeIntervalSince(date ?? .distantFuture)) < 1 }?.name
        }
        #expect(name(at: await engine.olderActivitiesStart()) == "Run 3")
        try await engine.loadOlderActivities()
        #expect(name(at: await engine.olderActivitiesStart()) == "Run 5")
        try await engine.freeUpSpace()
        #expect(await engine.olderActivitiesStart() == nil)
    }

    /// The activity the pages end at is moved on the server between two pages (its time put right):
    /// the cursor still goes on from where it was, so that's what says what's left.
    @Test func anActivityMovedBetweenPagesDoesntHideTheNext() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let start = try #require(await engine.olderActivitiesStart())
        for days in [40.0, -1] {  // far older, then newer than them all
            server.withState { state in
                let index = state.activities.firstIndex { $0.name == "Run 3" }
                if let index { state.activities[index].startDate = .now - Self.day * days }
            }
            await engine.sync()
            #expect(await engine.olderActivitiesStart() == start)
        }
        try await engine.loadOlderActivities(since: start - Self.day * 1.5)
        #expect(try cachedNames().contains("Run 4"))
    }

    /// With space just freed, reading starts at the newest again: it stops at the page that goes
    /// back past the date, not once past the cache. One exactly as old could share its time.
    @Test func readingStopsAtTheDateWantedAndGoesOnLater() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        while try await engine.loadOlderActivities() {}
        try await engine.freeUpSpace()
        let second = try #require(server.withState { $0.activities[1].startDate })
        let before = requests("GET activities")
        #expect(try await engine.loadOlderActivities(since: second + 60))
        #expect(requests("GET activities") - before == 1)
        #expect(try await engine.loadOlderActivities(since: second + 60))  // known now: not asked
        #expect(requests("GET activities") - before == 1)
        #expect(try cachedNames().count == 4)
        let end = try #require(await engine.olderActivitiesStart())
        #expect(try await engine.loadOlderActivities(since: end))  // exactly as old: reads on
        #expect(requests("GET activities") - before == 2)
        while try await engine.loadOlderActivities() {}
        #expect(try cachedNames() == (0..<7).map { "Run \($0)" })
    }

    @Test func whereOlderPagesStartIsKeptWithItsTime() throws {
        var activity = ActivityDTO.sample(name: "Run", sport: "Run", start: .now, meters: 1, seconds: 1)
        for next in ["abc", nil] {
            let older = OlderActivities(next: next, last: activity)
            #expect(older.start == activity.startDate)
            #expect(OlderActivities(kept: older.kept) == older)
        }
        activity.startDate = nil  // undated ones come last: everything dated has been read
        let undated = OlderActivities(next: "abc", last: activity)
        #expect(OlderActivities(kept: undated.kept) == undated)
        #expect(undated.start == .distantPast)
        // As versions before 0.46.0 kept it, without the time.
        let earlier = try #require(OlderActivities(kept: "\(activity.id.uuidString) abc"))
        #expect(earlier.after == activity.id)
        #expect(earlier.next == "abc")
        #expect(earlier.start == nil)
        #expect(OlderActivities(kept: "\(activity.id.uuidString) ")?.next == nil)
        for wrong in ["", " ", "abc", "|1 abc"] { #expect(OlderActivities(kept: wrong) == nil) }
    }

    /// The oldest activity stays for its queued change, and it's the one older pages went on
    /// from: the list must still read those between again.
    @Test func anOldActivityWithAChangeQueuedStaysAndLeavesNoGap() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        while try await engine.loadOlderActivities() {}
        let oldest = try #require(server.withState { $0.activities.last })
        try await engine.store.renameActivity(oldest.id, to: "Kept", onStrava: false)
        #expect(try await engine.freeUpSpace().activities == 2)
        #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 3", "Kept"])
        while try await engine.loadOlderActivities() {}
        #expect(try cachedNames() == ["Run 0", "Run 1", "Run 2", "Run 3", "Run 4", "Run 5", "Kept"])
    }

    /// A page on its way when space is freed is stopped: stored after, it would leave a gap.
    @Test func aPageBeingReadIsStopped() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.gate.hold("GET activities")
        let reading = Task { try await engine.loadOlderActivities() }
        await server.gate.arrival(of: "GET activities")
        let freeing = Task { try await engine.freeUpSpace() }
        server.gate.release("GET activities")
        _ = try await freeing.value
        _ = await reading.result
        while try await engine.loadOlderActivities() {}
        #expect(try cachedNames() == (0..<7).map { "Run \($0)" })
    }

    @Test func eachKindsNewestMeasurementsStay() async throws {
        let store = await SyncStore.make(container: container)
        func row(_ kind: String, _ daysAgo: Int) -> MeasurementDTO {
            MeasurementDTO(
                id: UUID(), kind: kind, value: 1, unit: "m", measuredAt: .now - Self.day * Double(daysAgo), source: "health",
                sourceName: nil, sampleID: nil
            )
        }
        // Weights each day for 10 days, and three waists before them all.
        try await store.applyMeasurements((0..<10).map { row("weight", $0) } + (20..<23).map { row("waist", $0) }, complete: true)
        let dropped = try await store.dropOlder(keeping: SyncStore.Kept(activities: 9, measurements: 5, perKind: 2, days: 9))
        #expect(dropped == SavedDataCounts(measurements: 6))
        let kinds = try ModelContext(container).fetch(FetchDescriptor<CachedMeasurement>()).map(\.kind)
        #expect(kinds.count { $0 == "weight" } == 5)
        #expect(kinds.count { $0 == "waist" } == 2)
    }

    @Test func aChartsAllReadsItsHistoryAgain() async throws {
        let start = DayKey(date: .now)
        var days: [DayDTO] = []
        var day: DayKey? = start
        while days.count < 6, let next = day {
            days.append(DayDTO(day: next, steps: 100))
            day = next.dayBefore
        }
        let all = days
        server.withState { $0.days = all }
        var limits = SyncEngine.Limits()
        limits.days = 2
        _ = try await makeEngine()
        let engine = SyncEngine(api: api, store: await SyncStore.make(container: container), limits: limits, cursors: cursors)
        await engine.sync()
        try await engine.loadAllDays()
        #expect(try await engine.savedData().days == 6)
        #expect(try await engine.freeUpSpace().days == 4)
        #expect(try await engine.savedData().days == 2)
        try await engine.loadAllDays()
        #expect(try await engine.savedData().days == 6)
    }
}
