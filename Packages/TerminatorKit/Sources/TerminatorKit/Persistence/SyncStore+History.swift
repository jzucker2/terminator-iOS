import Foundation
import SwiftData

/// What's older than a pull brings: activities past the newest the pull keeps, a page at a time
/// as the list scrolls, and a Health chart's whole history for "All" (the server's 0.73.0 pages
/// them). Kept in the cache like the rest, so they show offline too, and changed by `/changes`
/// as the rest are. They stay until the user frees up space (`SyncStore+SavedData`).
extension SyncStore {
    /// Stores an older page of activities (from the cursor a pull or an earlier page left). Only
    /// the stretch the page covers is checked for rows deleted on the server: a synced row
    /// strictly between its newest and oldest that isn't in it is gone. One with the same start
    /// as the page's first or last may sit on the page before or the next, so it stays.
    /// `last`: no more pages, so a synced row as old as it or older (or without a start time,
    /// which comes last) is gone too. Only rows in `cached` (taken before the page was asked
    /// for) can go: one a sync stored meanwhile is newer than the page's answer. Rows with a
    /// change still queued keep it, and rows newer than the page are never touched.
    public func applyOlderActivities(_ dtos: [ActivityDTO], last: Bool, cached: Set<UUID>) throws {
        let others = try upsertActivities(dtos)
        let dates = dtos.compactMap(\.startDate)
        let newest = dates.max()
        let oldest = dates.min()
        let pageHasUndated = dtos.contains { $0.startDate == nil }
        for row in others.values where row.syncState == .synced && cached.contains(row.remoteID) {
            let gone = if let start = row.startDate, let oldest, let newest {
                (start > oldest && start < newest) || (last && start <= oldest)
            } else {
                // Undated ones come last, after every dated one: a last page without any means
                // the server has none. (A page of undated ones only says nothing of the rest.)
                row.startDate == nil && last && !pageHasUndated
            }
            if gone { modelContext.delete(row) }
        }
        try modelContext.save()
    }

    /// Every cached activity's id: taken before a page is asked for, so storing it can't drop
    /// one a sync stored meanwhile.
    public func cachedActivityIDs() throws -> Set<UUID> {
        Set(try modelContext.fetch(FetchDescriptor<CachedActivity>()).map(\.remoteID))
    }

    /// Stores a kind's whole history (a chart's "All"): a synced row of that kind in `cached`
    /// (taken before the read began) that isn't in it is gone. One a sync stored meanwhile isn't
    /// in `cached`, so it stays; so do rows with a change queued, and other kinds'.
    public func applyHistory(measurements dtos: [MeasurementDTO], kind: String, cached: Set<UUID>) throws {
        let others = try upsertMeasurements(dtos)
        for (remoteID, row) in others where row.syncState == .synced && row.kind == kind && cached.contains(remoteID) {
            modelContext.delete(row)
        }
        try modelContext.save()
    }

    /// Stores every day's totals, as ``applyHistory(measurements:kind:cached:)`` does.
    public func applyHistory(days dtos: [DayDTO], cached: Set<String>) throws {
        let others = try upsertDays(dtos)
        for (key, row) in others where row.syncState == .synced && cached.contains(key) {
            modelContext.delete(row)
        }
        try modelContext.save()
    }

    /// The server ids of the cached measurements of `kind`, before its history is read.
    public func cachedMeasurementIDs(kind: String) throws -> Set<UUID> {
        let wanted = kind
        let rows = try modelContext.fetch(FetchDescriptor<CachedMeasurement>(predicate: #Predicate { $0.kind == wanted }))
        return Set(rows.compactMap(\.remoteID))
    }

    /// The cached days, before their history is read.
    public func cachedDayKeys() throws -> Set<String> {
        Set(try modelContext.fetch(FetchDescriptor<CachedDay>()).map(\.dayKey))
    }

    /// Which of these activities are cached.
    public func cachedActivities(among ids: [UUID]) throws -> Set<UUID> {
        let wanted = ids
        let rows = try modelContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { wanted.contains($0.remoteID) }))
        return Set(rows.map(\.remoteID))
    }

    /// When this activity started: the distant past without a start time, nil if it isn't cached.
    func activityStart(_ id: UUID) throws -> Date? {
        let target = id
        let row = try modelContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == target })).first
        return row.map { $0.startDate ?? .distantPast }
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
