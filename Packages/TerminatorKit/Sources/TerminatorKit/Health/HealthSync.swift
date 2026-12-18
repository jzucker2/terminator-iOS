import Foundation

/// Reads Apple Health (a ``HealthSource``) and sends it to the server (`POST /apple-health/samples`):
///
/// - **Measurements** (weight, waist, ...) from an anchor per kind, so each upload sends only
///   what's new since the last one, plus what was deleted in Health. The anchors are kept only
///   after the server took the upload, so an upload that fails offline is simply sent again
///   next time: Health itself is the queue.
/// - **Daily totals** (steps, distance, ...) for the last week, as Health sums them per day.
///   The server replaces a day sent again, so sending a week each time catches late watch syncs.
///
/// Only the groups the user has on (``HealthSyncChoices``, as saved) are read, watched and sent;
/// a group switched off keeps its anchors, so it carries on where it stopped when it's back on.
///
/// An actor, so calls overlap only at its waits; each method says what it does about a call let
/// in there.
public actor HealthSync {
    private let source: any HealthSource
    private let api: APIClient
    // UserDefaults is safe from any thread.
    nonisolated(unsafe) private let defaults: UserDefaults

    /// The types watched now.
    private var observedTypes: [String] = []
    /// What HealthKit was last told about waking the app for each type: nothing at launch, since
    /// it can't know what an earlier launch left, so each type is told once then.
    private var delivery: [String: Bool] = [:]
    private var changingDelivery = false
    /// Another call wanted delivery matched while a pass was under way.
    private var deliveryAskedAgain = false

    private var uploading: Task<HealthUploadSummary, any Error>?
    /// The groups that upload sends.
    private var uploadingGroups: Set<HealthSyncGroup> = []
    /// Goes up with each ``reset()``: an upload waiting its turn across one sends nothing.
    private var resets = 0
    /// Callers waiting for an upload under way (sharing it or waiting their turn), and tests
    /// waiting for them (``untilWaiting(_:)``).
    private var waiting = 0
    private var waitingWatchers: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    static let connectedKey = "health.connected"
    static let anchorPrefix = "health.anchor."
    public static let daysToSend = 7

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

    /// Asks to read the groups' types, so a group switched on later is asked for then.
    public func requestAuthorization(for groups: [HealthSyncGroup]) async throws {
        guard !groups.isEmpty else { return }
        try await source.requestAuthorization(for: groups)
        defaults.set(true, forKey: Self.connectedKey)
    }

    /// Forgets the anchors (on log out), so the next login sends everything again. An upload
    /// under way is stopped first: finishing later, it would keep its anchors after this.
    public func reset() async {
        resets += 1
        if let uploading {
            uploading.cancel()
            _ = try? await uploading.value
        }
        for kind in HealthMeasurementKind.allCases {
            defaults.removeObject(forKey: Self.anchorPrefix + kind.rawValue)
        }
    }

    // MARK: Watching

    /// Watches the groups' types for new samples, and has HealthKit wake the app for them, in
    /// place of what was watched before. Call at launch: HealthKit's observers don't survive the
    /// app being terminated.
    public func startObserving(_ groups: [HealthSyncGroup], onChange: @escaping @Sendable () async -> Void) async {
        guard isConnected else { return }
        let types = groups.flatMap(\.healthKitIdentifiers)
        if types != observedTypes {
            source.observe(types, onChange: onChange)  // at once: a call let in later sees it done
            observedTypes = types
        }
        await matchDelivery()  // also when unchanged: what HealthKit refused last time is asked again
    }

    /// Stops watching, and HealthKit waking the app, for every type.
    public func stopObserving() async {
        source.observe([]) {}
        observedTypes = []
        guard isConnected else { return }  // never asked: nothing was turned on
        await matchDelivery()
    }

    /// Turns background delivery on or off, a type at a time, until it matches what's watched.
    /// One call does it: a later one let in during its waits changes what's watched, which the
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
        let types = HealthSyncGroup.allCases.flatMap(\.healthKitIdentifiers)
        repeat {
            deliveryAskedAgain = false
            var refused: Set<String> = []
            // Looked for again after each wait: a type switched off during one is turned off next.
            while let type = types.first(where: { !refused.contains($0) && delivery[$0] != observedTypes.contains($0) }) {
                let on = observedTypes.contains(type)
                delivery[type] = on
                if await !source.setBackgroundDelivery(on, for: type) {
                    delivery[type] = nil
                    refused.insert(type)
                }
            }
        } while deliveryAskedAgain
    }

    // MARK: Uploading

    /// Sends what's new in the groups switched on (``HealthSyncChoices``, as saved when it starts,
    /// so a switch changed while it waits counts). Several callers at once (each observer fires)
    /// share one upload, if it sends every group switched on; otherwise they wait for it to end,
    /// then send their own (a group just switched on mustn't be left out, nor another's result
    /// taken as theirs). Throws `CancellationError` when stopped by a log out or reset, also
    /// when waiting across one, and when there's nothing switched on to send.
    public func upload() async throws -> HealthUploadSummary {
        let generation = resets
        while let running = uploading {
            waiting += 1
            notifyWaitingWatchers()
            defer { waiting -= 1 }
            if uploadingGroups.isSuperset(of: sending) {
                return try await running.value
            }
            _ = try? await running.value  // its failure is its own caller's
            guard resets == generation else { throw CancellationError() }
            if uploading == running { uploading = nil }
        }
        guard resets == generation else { throw CancellationError() }
        let groups = sending
        guard !groups.isEmpty else { throw CancellationError() }
        let task = Task { try await performUpload(groups) }
        uploading = task
        uploadingGroups = Set(groups)
        defer { if uploading == task { uploading = nil } }
        return try await task.value
    }

    private var sending: [HealthSyncGroup] { HealthSyncChoices.saved(in: defaults).sending }

    private func performUpload(_ groups: [HealthSyncGroup]) async throws -> HealthUploadSummary {
        var upload = HealthUpload()
        var anchors: [HealthMeasurementKind: Data] = [:]
        // A group off isn't read: its anchors stay as they were, for when it's back on.
        for kind in HealthMeasurementKind.allCases where groups.contains(.measurements) {
            let read = try await source.readMeasurements(kind, since: defaults.data(forKey: Self.anchorPrefix + kind.rawValue))
            upload.samples += read.samples
            upload.deleted += read.deleted
            anchors[kind] = read.anchor
        }
        if groups.contains(.dailyTotals) {
            upload.daily = try await source.dailyTotals(days: Self.daysToSend)
        }

        var summary = HealthUploadSummary()
        for batch in HealthUploadBatcher.batches(upload) {
            let result = try await api.send(API.uploadHealth(batch))
            summary.samples += result.stored + result.updated + result.unchanged
            summary.deleted += result.deleted
            summary.days += result.daily.stored + result.daily.updated + result.daily.unchanged
            summary.refused += result.refused.count + result.daily.refused.count
        }
        try Task.checkCancellation()  // stopped by a log out: keep no anchors
        for (kind, anchor) in anchors {
            defaults.set(anchor, forKey: Self.anchorPrefix + kind.rawValue)
        }
        summary.finishedAt = .now
        return summary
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
