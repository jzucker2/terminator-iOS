import Foundation
import SwiftData

/// What's older than a pull brings: activities past the newest the pull keeps, a page at a time
/// as the list scrolls, and a Health chart's whole history for "All" (the server's 0.73.0 pages
/// them). Kept in the cache like the rest, so they show offline too, and changed by `/changes`
/// as the rest are. Nothing prunes them yet (on the roadmap).
extension SyncStore {
    /// Stores an older page of activities (from the cursor a pull or an earlier page left). Only
    /// the stretch the page covers is checked for rows deleted on the server: a synced row
    /// between its newest and oldest that isn't in it is gone. `last`: no more pages, so a synced
    /// row older than it (or without a start time, which comes last) is gone too. Rows with a
    /// change still queued keep it, and rows newer than the page are never touched.
    public func applyOlderActivities(_ dtos: [ActivityDTO], last: Bool) throws {
        let others = try upsertActivities(dtos)
        let dates = dtos.compactMap(\.startDate)
        let newest = dates.max()
        let oldest = dates.min()
        let pageHasUndated = dtos.contains { $0.startDate == nil }
        for row in others.values where row.syncState == .synced {
            let gone = if let start = row.startDate, let oldest, let newest {
                (oldest...newest).contains(start) || (last && start < oldest)
            } else {
                // Undated ones come last, after every dated one: a last page without any means
                // the server has none. (A page of undated ones only says nothing of the rest.)
                row.startDate == nil && last && !pageHasUndated
            }
            if gone { modelContext.delete(row) }
        }
        try modelContext.save()
    }

    /// Which of these activities are cached.
    public func cachedActivities(among ids: [UUID]) throws -> Set<UUID> {
        let wanted = ids
        let rows = try modelContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { wanted.contains($0.remoteID) }))
        return Set(rows.map(\.remoteID))
    }

    /// Whether the measurement with this server id is cached.
    public func hasMeasurement(_ id: UUID) throws -> Bool {
        let target: UUID? = id
        return try modelContext.fetchCount(FetchDescriptor<CachedMeasurement>(predicate: #Predicate { $0.remoteID == target })) > 0
    }

    /// Whether this day's totals are cached.
    public func hasDay(_ day: DayKey) throws -> Bool {
        let key = day.rawValue
        return try modelContext.fetchCount(FetchDescriptor<CachedDay>(predicate: #Predicate { $0.dayKey == key })) > 0
    }

    /// Whether this user's profile is cached: if not, the cache is new (logged in again, or
    /// started over) and a `/changes` cursor kept from before would leave it empty.
    public func hasProfile(_ userID: UUID) throws -> Bool {
        let target = userID
        return try modelContext.fetchCount(FetchDescriptor<CachedProfile>(predicate: #Predicate { $0.userID == target })) > 0
    }

    /// The account whose data is cached.
    public func profileUserID() throws -> UUID? {
        try modelContext.fetch(FetchDescriptor<CachedProfile>()).first?.userID
    }
}
