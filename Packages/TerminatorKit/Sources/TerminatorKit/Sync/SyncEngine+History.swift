import Foundation

/// Where the next older page of activities starts: the cursor the last page read gave (nil: that
/// was the last), and the activity it starts after. It holds only while that activity is
/// cached: once the cache started over (logged in again), the pages read before are gone, and
/// going on from there would leave a gap.
struct OlderActivities: Equatable {
    var next: String?
    var after: UUID

    /// As kept beside the `/changes` cursor: the activity's id, then the cursor.
    init?(kept: String) {
        let parts = kept.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard let id = parts.first.flatMap({ UUID(uuidString: String($0)) }) else { return nil }
        after = id
        next = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
    }

    init(next: String?, after: UUID) {
        self.next = next
        self.after = after
    }

    var kept: String { "\(after.uuidString) \(next ?? "")" }
}

/// What's older than a pull brings (the server's 0.73.0 pages it all): activities past the
/// newest `Limits.activities`, a page at a time as the list scrolls, and a Health chart's whole
/// history when it shows "All". Both are stored in the cache, so they show offline afterwards.
/// They need the server: offline, they throw ``APIError/offline(_:)`` and the cache is as it was.
extension SyncEngine {
    static let olderActivitiesName = "olderActivities"

    /// Whether there are older activities than the cache has: nil when unknown (none read yet
    /// since the cache started, or it started over), so the list tries.
    public func olderActivitiesRemain() async -> Bool? {
        guard let kept = try? await keptOlderActivities() else { return nil }
        return kept.next != nil
    }

    /// When the activity older pages go on after started: every one still to read is as old, or
    /// older. (Not the oldest cached: one opened from a link, or kept for its queued change, can
    /// be far older than what's been read.) Nil when unknown, as above; the distant past when
    /// it has no start time, since those come last.
    public func olderActivitiesStart() async -> Date? {
        guard let kept = try? await keptOlderActivities() else { return nil }
        return try? await store.activityStart(kept.after)
    }

    /// Reads the next older page of activities into the cache, and says whether there are more.
    /// It goes on from where the last pull or page ended. When that isn't known, it starts again
    /// from the newest, past the pages already cached, to the first that brings any new.
    @discardableResult
    public func loadOlderActivities() async throws -> Bool {
        try await untilCancelled { try await self.readOlderActivities() }
    }

    private func readOlderActivities() async throws -> Bool {
        let kept = try await keptOlderActivities()
        if let kept, kept.next == nil { return false }
        var cursor = kept?.next
        while true {
            // Before asking: what a sync stores meanwhile isn't the page's to drop.
            let cached = try await store.cachedActivityIDs()
            let page = try await api.send(API.activities(limit: limits.activityPageSize, cursor: cursor))
            try Task.checkCancellation()
            try await store.applyOlderActivities(page.items, last: page.nextCursor == nil, cached: cached)
            cursor = page.nextCursor
            guard let last = page.items.last else { return false }
            try await keepOlderActivities(OlderActivities(next: cursor, after: last.id), unlessFurther: false)
            // Pages are newest first: one whose last activity wasn't cached went past the cache.
            if cursor == nil || !cached.contains(last.id) { return cursor != nil }
        }
    }

    /// Keeps where older pages start. `unlessFurther`: a pull's, which doesn't replace one
    /// that older pages read since have taken further back.
    func keepOlderActivities(_ older: OlderActivities, unlessFurther: Bool) async throws {
        guard let (server, user) = try await account() else { return }
        if unlessFurther, let kept = try await keptOlderActivities(), kept != older { return }
        cursors.set(older.kept, name: Self.olderActivitiesName, server: server, user: user)
    }

    /// Where older pages start, if it still holds (the activity it starts after is cached).
    private func keptOlderActivities() async throws -> OlderActivities? {
        guard let (server, user) = try await account(),
              let kept = cursors.cursor(Self.olderActivitiesName, server: server, user: user).flatMap(OlderActivities.init(kept:)),
              try await store.cachedActivities(among: [kept.after]).contains(kept.after)
        else { return nil }
        return kept
    }

    func account() async throws -> (URL, UUID)? {
        guard let server = await api.currentCredentials?.serverURL, let user = try await store.profileUserID() else { return nil }
        return (server, user)
    }

    // MARK: A chart's whole history

    /// Reads every measurement of `kind` into the cache, following the server's pages (its
    /// `Link` header), for a chart's "All". Once a launch: after that, `/changes` keeps it up.
    public func loadAllMeasurements(kind: String) async throws {
        try await untilCancelled { try await self.readAllMeasurements(kind: kind) }
    }

    private func readAllMeasurements(kind: String) async throws {
        let name = "measurements \(kind)"
        if let oldest = historyRead[name].flatMap(UUID.init(uuidString:)), try await store.hasMeasurement(oldest) { return }
        let cached = try await store.cachedMeasurementIDs(kind: kind)
        var all: [MeasurementDTO] = []
        var next: Endpoint<[MeasurementDTO]>? = API.measurements(limit: limits.historyPageSize, kind: kind)
        while let request = next {
            let page = try await api.sendPage(request)
            all += page.items
            next = page.next
        }
        try Task.checkCancellation()
        try await store.applyHistory(measurements: all, kind: kind, cached: cached)
        historyRead[name] = all.last?.id.uuidString
    }

    /// Reads every day's totals into the cache, a page of days at a time back from the newest
    /// (`until` the day before the oldest one read), for a chart's "All". Once a launch.
    public func loadAllDays() async throws {
        try await untilCancelled { try await self.readAllDays() }
    }

    private func readAllDays() async throws {
        let name = "days"
        if let oldest = historyRead[name].flatMap(DayKey.init(rawValue:)), try await store.hasDay(oldest) { return }
        let cached = try await store.cachedDayKeys()
        var all: [DayDTO] = []
        var until: DayKey?
        while true {
            let page = try await api.send(API.days(limit: limits.historyPageSize, until: until))
            all += page
            // Each page has its days whole: one short of the limit is the last.
            guard page.count == limits.historyPageSize, let oldest = page.map(\.day).min() else { break }
            until = oldest.dayBefore
        }
        try Task.checkCancellation()
        try await store.applyHistory(days: all, cached: cached)
        historyRead[name] = all.map(\.day).min()?.rawValue
    }

    /// Runs a read as a task ``cancelSyncs()`` cancels and waits for, as it does a sync, so
    /// nothing it read is stored once the cache is wiped (log out, reset).
    private func untilCancelled<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        guard stoppingReads == 0 else { throw CancellationError() }
        let task = Task { try await work() }
        let id = UUID()
        historyReads[id] = HistoryReadTask(cancel: { task.cancel() }, done: Task { _ = try? await task.value })
        defer { historyReads[id] = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

/// A history read under way: how to stop it, and a task that ends when it has.
struct HistoryReadTask {
    let cancel: @Sendable () -> Void
    let done: Task<Void, Never>
}

extension DayKey {
    /// The day before, as the server counts days (Gregorian).
    var dayBefore: DayKey? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = date(calendar: calendar), let before = calendar.date(byAdding: .day, value: -1, to: date) else { return nil }
        return DayKey(date: before, calendar: calendar)
    }
}
