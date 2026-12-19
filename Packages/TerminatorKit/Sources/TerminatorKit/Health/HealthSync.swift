import Foundation

/// Reads Apple Health (a ``HealthSource``) and sends it to the server (`POST /apple-health/samples`):
///
/// - **Measurements** (weight, waist, ...) from an anchor per kind, so each upload sends only
///   what's new since the last one, plus what was deleted in Health. The anchors are kept only
///   after the server took the upload, so an upload that fails offline is simply sent again
///   next time: Health itself is the queue.
/// - **Daily totals** (steps, distance, ...) for the last week, as Health sums them per day.
///   The server replaces a day sent again, so sending a week each time catches late watch syncs.
///   Older days go only in a backfill (``backfill(pause:onProgress:)``).
///
/// Only the kinds the user has on (``HealthSyncChoices``, as saved) are read, watched and sent;
/// a kind switched off keeps its anchor, so it carries on where it stopped when it's back on.
///
/// An actor, so calls overlap only at its waits; each method says what it does about a call let
/// in there.
public actor HealthSync {
    private let source: any HealthSource
    private let api: APIClient
    // UserDefaults is safe from any thread.
    nonisolated(unsafe) private let defaults: UserDefaults

    /// The types watched now, and those HealthKit may wake the app for.
    private var observedTypes: [String] = []
    private var wakingTypes: Set<String> = []
    /// What HealthKit was last told about waking the app for each type: nothing at launch, since
    /// it can't know what an earlier launch left, so each type is told once then.
    private var delivery: [String: Bool] = [:]
    private var changingDelivery = false
    /// Another call wanted delivery matched while a pass was under way.
    private var deliveryAskedAgain = false

    private var uploading: Task<HealthUploadSummary, any Error>?
    /// The kinds that upload sends.
    private var uploadingKinds: Set<HealthSyncKind> = []
    private var backfilling = false
    /// Goes up with each ``reset()``: an upload waiting its turn across one sends nothing, and a
    /// backfill stops.
    private var resets = 0
    /// Callers waiting for an upload under way (sharing it or waiting their turn), and tests
    /// waiting for them (``untilWaiting(_:)``).
    private var waiting = 0
    private var waitingWatchers: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    static let connectedKey = "health.connected"
    static let anchorPrefix = "health.anchor."
    public static let daysToSend = 7
    /// Days a backfill reads and sends at a time: 200 days of the five daily kinds is the server's
    /// 1000 entries an upload.
    public static let backfillDays = 200

    public init(source: any HealthSource, api: APIClient, defaults: UserDefaults = .standard) {
        self.source = source
        self.api = api
        self.defaults = defaults
    }

    /// Whether the user has been asked (HealthKit never says whether reading was allowed).
    nonisolated public var isConnected: Bool {
        defaults.bool(forKey: Self.connectedKey)
    }

    // MARK: Permission

    /// Asks to read the kinds' types, so a kind switched on later is asked for then.
    public func requestAuthorization(for kinds: [HealthSyncKind]) async throws {
        guard !kinds.isEmpty else { return }
        try await source.requestAuthorization(for: kinds)
        defaults.set(true, forKey: Self.connectedKey)
    }

    /// Forgets the anchors and a backfill's progress (on log out), so the next login sends
    /// everything again. An upload under way is stopped first: finishing later, it would keep its
    /// anchors after this. A backfill under way stops at its next step.
    public func reset() async {
        resets += 1
        if let uploading {
            uploading.cancel()
            _ = try? await uploading.value
        }
        for kind in HealthMeasurementKind.allCases {
            defaults.removeObject(forKey: Self.anchorPrefix + kind.rawValue)
        }
        HealthBackfillProgress.clear(in: defaults)
    }

    // MARK: Watching

    /// Watches the kinds' types for new samples, in place of what was watched before, and has
    /// HealthKit wake the app for them if `wakesApp`. Call at launch: HealthKit's observers don't
    /// survive the app being terminated.
    public func startObserving(
        _ kinds: [HealthSyncKind], wakesApp: Bool = true, onChange: @escaping @Sendable () async -> Void
    ) async {
        guard isConnected else { return }
        let types = HealthSyncKind.identifiers(of: kinds)
        if types != observedTypes {
            source.observe(types, onChange: onChange)  // at once: a call let in later sees it done
            observedTypes = types
        }
        wakingTypes = wakesApp ? Set(types) : []
        await matchDelivery()  // also when unchanged: what HealthKit refused last time is asked again
    }

    /// Stops watching, and HealthKit waking the app, for every type.
    public func stopObserving() async {
        source.observe([]) {}
        observedTypes = []
        wakingTypes = []
        guard isConnected else { return }  // never asked: nothing was turned on
        await matchDelivery()
    }

    /// Turns background delivery on or off, a type at a time, until it matches what may wake the
    /// app. One call does it: a later one let in during its waits changes what may, which the
    /// one under way sees before its next step, so it never ends with a type left wrong. A type
    /// HealthKit refuses is left unknown, so the next call asks again, and skipped until then; a
    /// call arriving during the pass has it run once more at its end, so that ask isn't lost.
    private func matchDelivery() async {
        guard !changingDelivery else {
            deliveryAskedAgain = true
            return
        }
        changingDelivery = true
        defer { changingDelivery = false }
        let types = HealthSyncKind.identifiers(of: HealthSyncKind.allCases)
        repeat {
            deliveryAskedAgain = false
            var refused: Set<String> = []
            // Looked for again after each wait: a type switched off during one is turned off next.
            while let type = types.first(where: { !refused.contains($0) && delivery[$0] != wakingTypes.contains($0) }) {
                let on = wakingTypes.contains(type)
                delivery[type] = on
                if await !source.setBackgroundDelivery(on, for: type) {
                    delivery[type] = nil
                    refused.insert(type)
                }
            }
        } while deliveryAskedAgain
    }

    // MARK: Uploading

    /// Sends what's new in the kinds switched on (``HealthSyncChoices``, as saved when it starts,
    /// so a switch changed while it waits counts). Several callers at once (each observer fires)
    /// share one upload, if it sends every kind switched on; otherwise they wait for it to end,
    /// then send their own (a kind just switched on mustn't be left out, nor another's result
    /// taken as theirs). Throws `CancellationError` when stopped by a log out or reset, also
    /// when waiting across one, and when there's nothing switched on to send.
    public func upload() async throws -> HealthUploadSummary {
        let generation = resets
        while let running = uploading {
            waiting += 1
            notifyWaitingWatchers()
            defer { waiting -= 1 }
            if uploadingKinds.isSuperset(of: sending) {
                return try await running.value
            }
            _ = try? await running.value  // its failure is its own caller's
            guard resets == generation else { throw CancellationError() }
            if uploading == running { uploading = nil }
        }
        guard resets == generation else { throw CancellationError() }
        let kinds = sending
        guard !kinds.isEmpty else { throw CancellationError() }
        let task = Task { try await performUpload(kinds) }
        uploading = task
        uploadingKinds = Set(kinds)
        defer { if uploading == task { uploading = nil } }
        return try await task.value
    }

    private var sending: [HealthSyncKind] { HealthSyncChoices.saved(in: defaults).sendingKinds }

    private func performUpload(_ kinds: [HealthSyncKind]) async throws -> HealthUploadSummary {
        var upload = HealthUpload()
        var anchors: [HealthMeasurementKind: Data] = [:]
        // A kind off isn't read: its anchor stays as it was, for when it's back on.
        for case let .measurement(kind) in kinds {
            let read = try await source.readMeasurements(kind, since: defaults.data(forKey: Self.anchorPrefix + kind.rawValue))
            upload.samples += read.samples
            upload.deleted += read.deleted
            anchors[kind] = read.anchor
        }
        let daily = Self.dailyKinds(kinds)
        if !daily.isEmpty {
            let today = DayKey(date: .now)
            upload.daily = try await source.dailyTotals(daily, from: today.adding(days: -(Self.daysToSend - 1)), through: today)
        }

        var summary = HealthUploadSummary()
        for batch in HealthUploadBatcher.batches(upload) {
            summary.add(try await api.send(API.uploadHealth(batch)))
        }
        try Task.checkCancellation()  // stopped by a log out: keep no anchors
        for (kind, anchor) in anchors {
            defaults.set(anchor, forKey: Self.anchorPrefix + kind.rawValue)
        }
        summary.finishedAt = .now
        return summary
    }

    private static func dailyKinds(_ kinds: [HealthSyncKind]) -> Set<DailyTotalKind> {
        Set(kinds.compactMap { kind in
            guard case let .daily(daily) = kind else { return nil }
            return daily
        })
    }

    // MARK: Backfill

    /// Starts a backfill of the daily totals switched on, `range` back from `today`, in place of
    /// any before it (finished or stopped), and saves where it starts. Run it with
    /// ``backfill(pause:onProgress:)``. Throws `CancellationError` when no daily total is on,
    /// while a backfill is running or starting (it would replace the progress that one saves),
    /// and when its task is cancelled, or a log out or reset comes, while it reads Health (it
    /// saves nothing then, so the next login isn't offered it).
    public func startBackfill(_ range: HealthBackfillRange, today: DayKey = DayKey(date: .now)) async throws -> HealthBackfillProgress {
        let kinds = Self.dailyKinds(sending)
        guard !kinds.isEmpty, !backfilling else { throw CancellationError() }
        backfilling = true
        defer { backfilling = false }
        let generation = resets
        let first: DayKey
        if let months = range.months {
            first = today.adding(months: -months)
        } else {
            // Nothing in Health at all: done before it starts.
            first = try await source.earliestDay(of: kinds) ?? today.adding(days: 1)
        }
        // Stopped while it read Health, or a log out or reset meanwhile: nothing saved.
        try Task.checkCancellation()
        guard resets == generation else { throw CancellationError() }
        var progress = HealthBackfillProgress(range: range, first: max(first, HealthBackfillRange.oldestDay), last: today)
        if progress.isDone { progress.finishedAt = .now }  // nothing to send: said so, not left blank
        progress.save(in: defaults)
        return progress
    }

    /// Sends the saved backfill's days, oldest first, `backfillDays` at a time, saving after each
    /// step so one stopped carries on from where it got to; `onProgress` hears each step. Safe to
    /// run again over days already sent: the server replaces a day's totals. Waits `pause`
    /// between steps, so it never keeps the server busy. Stops with `CancellationError` when its
    /// task is cancelled, on a log out or reset, or if one is already running; and with the
    /// upload's error (offline, refused), its progress kept. Daily totals switched off since it
    /// started aren't sent.
    @discardableResult
    public func backfill(
        pause: Duration = .seconds(1), onProgress: @escaping @Sendable (HealthBackfillProgress) async -> Void = { _ in }
    ) async throws -> HealthBackfillProgress? {
        guard !backfilling else { throw CancellationError() }
        guard var progress = HealthBackfillProgress.saved(in: defaults) else { return nil }
        backfilling = true
        defer { backfilling = false }
        let generation = resets
        while !progress.isDone {
            let kinds = Self.dailyKinds(sending)
            guard !kinds.isEmpty else { throw CancellationError() }
            let last = min(progress.next.adding(days: Self.backfillDays - 1), progress.last)
            let daily = try await source.dailyTotals(kinds, from: progress.next, through: last)
            for batch in HealthUploadBatcher.batches(HealthUpload(daily: daily)) {
                try Task.checkCancellation()
                guard resets == generation else { throw CancellationError() }
                let result = try await api.send(API.uploadHealth(batch))
                progress.sent += result.daily.stored + result.daily.updated + result.daily.unchanged
            }
            // Stopped by a log out while it waited: its progress was cleared, so don't save it again.
            guard resets == generation else { throw CancellationError() }
            progress.next = last.adding(days: 1)
            if progress.isDone { progress.finishedAt = .now }
            progress.save(in: defaults)
            await onProgress(progress)
            if !progress.isDone {
                try await Task.sleep(for: pause)
            }
        }
        return progress
    }

    // MARK: For tests

    /// Returns once `count` uploads are waiting for another to end.
    func untilWaiting(_ count: Int) async {
        guard waiting < count else { return }
        await withCheckedContinuation { waitingWatchers.append((count, $0)) }
    }

    private func notifyWaitingWatchers() {
        let ready = waitingWatchers.filter { $0.count <= waiting }
        waitingWatchers.removeAll { $0.count <= waiting }
        ready.forEach { $0.continuation.resume() }
    }
}

extension HealthUploadSummary {
    mutating func add(_ result: HealthUploadResult) {
        samples += result.stored + result.updated + result.unchanged
        deleted += result.deleted
        days += result.daily.stored + result.daily.updated + result.daily.unchanged
        refused += result.refused.count + result.daily.refused.count
    }
}
