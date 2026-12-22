import Foundation
import SwiftData

/// How many rows of each kind that grows: what's saved, or what's older than a pull keeps.
public struct SavedDataCounts: Sendable, Equatable {
    public var activities: Int
    public var measurements: Int
    public var days: Int

    public init(activities: Int = 0, measurements: Int = 0, days: Int = 0) {
        self.activities = activities
        self.measurements = measurements
        self.days = days
    }

    public var isEmpty: Bool { self == SavedDataCounts() }
}

/// Dropping what the list and the charts read past a pull (``SyncEngine/freeUpSpace()``), which
/// otherwise only grows.
extension SyncStore {
    /// What's kept: as many of the newest as a pull brings. `perKind`: and as many of each kind
    /// of measurement, so one taken now and then (a waist) isn't crowded out by daily weights.
    struct Kept: Sendable {
        var activities: Int
        var measurements: Int
        var perKind: Int
        var days: Int
    }

    func savedCounts() throws -> SavedDataCounts {
        SavedDataCounts(
            activities: try modelContext.fetchCount(FetchDescriptor<CachedActivity>()),
            measurements: try modelContext.fetchCount(FetchDescriptor<CachedMeasurement>()),
            days: try modelContext.fetchCount(FetchDescriptor<CachedDay>())
        )
    }

    /// How many ``dropOlder(keeping:)`` would drop.
    func olderCounts(keeping kept: Kept) throws -> SavedDataCounts {
        try older(than: kept).counts
    }

    /// Drops what's older than `kept`, and says how many. Never a row with a change still queued,
    /// nor injuries, their check-ins, gear or settings, which a pull brings whole.
    func dropOlder(keeping kept: Kept) throws -> SavedDataCounts {
        let older = try older(than: kept)
        older.activities.forEach(modelContext.delete)
        older.measurements.forEach(modelContext.delete)
        older.days.forEach(modelContext.delete)
        try modelContext.save()
        return older.counts
    }

    private struct Older {
        var activities: [CachedActivity]
        var measurements: [CachedMeasurement]
        var days: [CachedDay]

        var counts: SavedDataCounts {
            SavedDataCounts(activities: activities.count, measurements: measurements.count, days: days.count)
        }
    }

    private func older(than kept: Kept) throws -> Older {
        // Newest first; activities without a start time come last, as on the server.
        let activities = try modelContext.fetch(
            FetchDescriptor<CachedActivity>(sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        )
        let measurements = try modelContext.fetch(
            FetchDescriptor<CachedMeasurement>(sortBy: [SortDescriptor(\.measuredAt, order: .reverse)])
        )
        let days = try modelContext.fetch(FetchDescriptor<CachedDay>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
        var seen: [String: Int] = [:]
        let olderMeasurements = measurements.enumerated().filter { index, row in
            seen[row.kind, default: 0] += 1
            return index >= kept.measurements && seen[row.kind, default: 0] > kept.perKind && row.syncState == .synced
        }
        return Older(
            activities: activities.dropFirst(kept.activities).filter { $0.syncState == .synced },
            measurements: olderMeasurements.map(\.element),
            days: days.dropFirst(kept.days).filter { $0.syncState == .synced }
        )
    }
}
