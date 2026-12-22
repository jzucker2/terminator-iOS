import Foundation

/// Settings › Sync › Saved data: how much is saved on the phone, and dropping what's older than
/// a pull keeps. What's dropped is still on the server, and is read again as it was the first
/// time: as the list scrolls to it, or a chart shows "All".
extension SyncEngine {
    private var kept: SyncStore.Kept {
        SyncStore.Kept(
            activities: limits.activities, measurements: limits.measurements, perKind: limits.measurementsKeptPerKind, days: limits.days
        )
    }

    public func savedData() async throws -> SavedDataCounts {
        try await store.savedCounts()
    }

    /// What ``freeUpSpace()`` would drop.
    public func olderSavedData() async throws -> SavedDataCounts {
        try await store.olderCounts(keeping: kept)
    }

    /// Drops the older rows, and says how many. No history read runs meanwhile: a page stored
    /// after the ones before it were dropped would leave a gap in the list for good.
    @discardableResult
    public func freeUpSpace() async throws -> SavedDataCounts {
        stoppingReads += 1
        defer { stoppingReads -= 1 }
        await stopHistoryReads()
        // Where older pages went on from, and which histories were read whole, no longer hold,
        // even when the row they go by stays (it has a change queued, say).
        if let (server, user) = try await account() {
            cursors.set(nil, name: Self.olderActivitiesName, server: server, user: user)
        }
        historyRead = [:]
        return try await store.dropOlder(keeping: kept)
    }
}
