import Foundation

/// How a sync went.
public struct SyncReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case succeeded
        /// The server couldn't be reached. Queued changes wait for the next try.
        case offline
        /// The login stopped working.
        case unauthorized
        /// Stopped by ``SyncEngine/cancelSyncs()`` (log out).
        case cancelled
        case failed(String)
    }

    public var outcome: Outcome
    /// Queued changes the server took.
    public var sent: Int
    /// Queued changes still waiting.
    public var pending: Int
    public var finishedAt: Date
}

/// Keeps the cache and the server in step: sends queued changes (the outbox), then pulls what's
/// new. Network calls run on ``APIClient``, cache writes on ``SyncStore``: neither on the main
/// thread.
public actor SyncEngine {
    public struct Limits: Sendable {
        /// Activities pulled, newest first, in pages of `activityPageSize`. Older ones come a page
        /// at a time as the list scrolls past them (``SyncEngine/loadOlderActivities()``).
        public var activities = 600
        public var activityPageSize = 200
        /// Measurements and days pulled; a chart's "All" reads the rest of its history, in
        /// pages of `historyPageSize` (the most the server sends at once).
        public var measurements = 500
        public var days = 366
        public var historyPageSize = 5000
        /// The most the server sends at once.
        public var exercisePageSize = 500
        public var workoutPageSize = 100
        /// Of each kind of measurement, how many of the newest ``SyncEngine/freeUpSpace()`` keeps
        /// whatever the others' number: enough for the list, and its changes over a month.
        public var measurementsKeptPerKind = 60
        /// Tries at a queued change that keeps failing (5xx, 429) before giving up on it. Being
        /// offline doesn't count.
        public var maxAttempts = 5
        /// How long a change waits after each failed try (the first, the second, ...; the last
        /// for any after), so a struggling server isn't asked again at every sync: with five
        /// tries, it's given up on about 2.5 hours after the first failed.
        public var retryWaits: [TimeInterval] = [60, 5 * 60, 30 * 60, 2 * 60 * 60]

        /// The wait after `failedTries` failed tries (1 or more).
        func retryWait(afterFailedTries failedTries: Int) -> TimeInterval {
            guard let last = retryWaits.last else { return 0 }
            return failedTries - 1 < retryWaits.count ? retryWaits[max(failedTries - 1, 0)] : last
        }

        public init() {}
    }

    /// What a sync pulls after sending the outbox.
    public enum Pull: Int, Sendable, Comparable {
        /// Nothing: only sends.
        case none
        /// What changed since the last pull (`GET /changes`), or everything when the server says
        /// to (``ChangesDTO/reset``), or the cache is new.
        case changes
        /// Everything, whatever the cursor (pull to refresh).
        case everything

        public static func < (lhs: Pull, rhs: Pull) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let api: APIClient
    nonisolated public let store: SyncStore
    let limits: Limits
    nonisolated let cursors: ChangesCursors
    /// The time now: a fixed one in tests, which then don't wait for real.
    let now: @Sendable () -> Date
    /// A sync for when the oldest queued change's wait ends (``scheduleRetry(at:)``).
    var retry: Task<Void, Never>?
    private var running: Task<SyncReport, Never>?
    /// The sync that callers arriving while one runs share (see ``sync(_:)``).
    private var followUp: Task<SyncReport, Never>?
    /// Going back to the default name presets, while it's on its way: ``cancelSyncs()`` stops it
    /// too, so an answer arriving after logging out isn't stored in the wiped cache.
    private var resetting: Task<Void, any Error>?
    private var followUpPull = Pull.none
    /// What screens have asked the next sync to read too (``startRead(_:)``).
    var screenReads = ScreenReads()
    /// More than 0 while ``cancelSyncs()`` runs: no screen's read starts then.
    var stoppingSyncs = 0
    /// The histories a chart's "All" has read in full since launch, by name (`days`, a kind),
    /// with the oldest row each brought: while that's still cached, there's nothing to read again.
    var historyRead: [String: String] = [:]
    /// History reads under way (older activities, a chart's "All"), which ``cancelSyncs()``
    /// stops with the syncs.
    var historyReads: [UUID: HistoryReadTask] = [:]
    /// Above 0 while ``cancelSyncs()`` runs: a history read asked for then ends cancelled.
    var stoppingReads = 0

    /// `cursors`: where the `/changes` cursor is kept (the app's UserDefaults; in memory for tests).
    public init(
        api: APIClient, store: SyncStore, limits: Limits = Limits(), cursors: ChangesCursors = .inMemory(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.api = api
        self.store = store
        self.limits = limits
        self.cursors = cursors
        self.now = now
    }

    // MARK: Changes from the app (cache first, then the server)

    public func renameActivity(_ id: UUID, to name: String, onStrava: Bool, preset: Bool = false) async throws {
        try await store.renameActivity(id, to: name, onStrava: onStrava, preset: preset)
        kick()
    }

    public func editActivity(_ id: UUID, _ edit: ActivityEdit) async throws {
        try await store.editActivity(id, edit)
        kick()
    }

    @discardableResult
    public func addMeasurement(_ measurement: NewMeasurement, localID: UUID = UUID()) async throws -> UUID {
        try await store.addMeasurement(measurement, localID: localID, now: now())
        kick()
        return localID
    }

    public func deleteMeasurement(localID: UUID) async throws {
        try await store.deleteMeasurement(localID: localID)
        kick()
    }

    public func deleteDay(_ day: DayKey) async throws {
        try await store.deleteDay(day)
        kick()
    }

    public func changeGear(_ id: String, _ change: GearChange) async throws {
        try await store.changeGear(id, change)
        kick()
    }

    /// Changes preferences: shown at once, and queued, a setting at a time.
    public func changePreferences(_ update: PreferencesUpdate) async throws {
        try await store.changePreferences(update)
        kick()
    }

    /// Replaces the workout rotation's rules (empty days remove it).
    public func setRotation(_ rules: RotationRules) async throws {
        try await store.setRotation(rules)
        kick()
    }

    /// Changes one sport type's name presets: shown at once, and queued.
    public func changeNamePresets(_ change: NamePresetChange) async throws {
        try await store.changeNamePresets(change)
        kick()
    }

    /// Puts the name presets back to the server's defaults. Online only, since only the server
    /// knows them, and not while a change to them waits to be sent: it would land on top.
    public func resetNamePresets() async throws {
        // Kept before anything is awaited, the check included, so a ``cancelSyncs()`` at any
        // point of it stops it.
        let reset = Task { [api, store] in
            guard try await !store.hasQueuedNamePresets() else {
                throw NamePresetChange.Problem(message: "Your changes to the presets are still being sent. Try again once they are.")
            }
            try Task.checkCancellation()
            let presets = try await api.send(API.resetNamePresets())
            try Task.checkCancellation()
            try await store.applyNamePresets(presets)
        }
        resetting = reset
        defer { if resetting == reset { resetting = nil } }
        try await reset.value
    }

    @discardableResult
    public func addInjury(_ fields: InjuryFields, localID: UUID = UUID()) async throws -> UUID {
        let id = try await store.addInjury(fields, localID: localID)
        kick()
        return id
    }

    public func updateInjury(_ localID: UUID, _ fields: InjuryFields) async throws {
        try await store.updateInjury(localID, fields)
        kick()
    }

    public func deleteInjury(_ localID: UUID) async throws {
        try await store.deleteInjury(localID)
        kick()
    }

    public func checkIn(_ injuryLocalID: UUID, _ fields: CheckInFields, localID: UUID = UUID()) async throws {
        try await store.checkIn(injuryLocalID, fields, localID: localID)
        kick()
    }

    public func deleteCheckIn(_ localID: UUID) async throws {
        try await store.deleteCheckIn(localID)
        kick()
    }

    /// Sends queued changes soon, without the caller waiting.
    func kick() {
        Task(priority: .utility) { await self.sync(pull: false) }
    }

    // MARK: Syncing

    /// Sends queued changes, then (with `pull`) fetches what changed on the server.
    @discardableResult
    public func sync(pull: Bool = true) async -> SyncReport {
        await sync(pull ? .changes : .none)
    }

    /// Sends queued changes, then pulls as `pull` says.
    ///
    /// One sync runs at a time. A caller that arrives while one runs waits for a single follow-up
    /// sync, shared with every other caller that arrives meanwhile (pulling the most any of them
    /// asked for). So a change queued after a sync started is always sent, and ten callers at once
    /// (each Health observer, say) cost two syncs, not ten.
    @discardableResult
    public func sync(_ pull: Pull) async -> SyncReport {
        // Joining the follow-up comes first: between the running sync ending and its follow-up
        // starting, `running` is nil, and starting another sync then would run two at once.
        if let followUp {
            followUpPull = max(followUpPull, pull)
            return await followUp.value
        }
        guard let previous = running else {
            return await run(pull: pull)
        }
        followUpPull = max(followUpPull, pull)
        let task = Task(priority: .utility) { () -> SyncReport in
            _ = await previous.value
            followUp = nil
            let pulls = followUpPull
            followUpPull = .none
            guard !Task.isCancelled else { return await report(.cancelled, sent: 0) }
            return await run(pull: pulls)
        }
        followUp = task
        return await task.value
    }

    /// Starts a sync now. Only called when none is running.
    private func run(pull: Pull) async -> SyncReport {
        // The task clears `running` itself, on this actor, as its last step.
        let task = Task(priority: .utility) { () -> SyncReport in
            let report = await syncOnce(pull: pull)
            running = nil
            return report
        }
        running = task
        return await task.value
    }

    /// Stops any sync that's running or waiting, and returns once they've ended. Before wiping
    /// the cache (log out), so a pull that was under way can't write the old data back.
    public func cancelSyncs() async {
        stoppingSyncs += 1
        defer { stoppingSyncs -= 1 }
        // Before any wait here: one asked for whose sync hasn't started isn't among those below.
        screenReads.running.values.forEach { $0.cancel() }
        retry?.cancel()
        retry = nil
        if let resetting {
            resetting.cancel()
            _ = try? await resetting.value
        }
        let tasks = [running, followUp].compactMap(\.self)
        // No history read starts while this runs (it ends cancelled), and every one under way is
        // stopped and waited for, also one that started during a wait here.
        stoppingReads += 1
        defer { stoppingReads -= 1 }
        historyReads.values.forEach { $0.cancel() }  // before waiting for the syncs
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            _ = await task.value
        }
        for read in screenReads.running.values { _ = await read.result }
        screenReads.workoutsRead = nil  // what's been read may be about to go
        await stopHistoryReads()
        // A sync cancelled after sending may have scheduled a try before it ended.
        retry?.cancel()
        retry = nil
    }

    /// Stops every history read under way and waits for it. The caller holds ``stoppingReads``
    /// up, so none starts meanwhile.
    func stopHistoryReads() async {
        var waited: Set<UUID> = []
        while let (id, read) = historyReads.first(where: { !waited.contains($0.key) }) {
            read.cancel()
            await read.done.value
            waited.insert(id)
        }
    }

    private func syncOnce(pull: Pull) async -> SyncReport {
        var outcome = SyncReport.Outcome.succeeded
        var sent = 0
        do {
            // Pull to refresh is the user asking to try now: a change waiting after a failed try
            // goes too.
            let push = try await pushPending(sendingWaiting: pull == .everything)
            sent = push.sent
            if let next = push.nextTry, !Task.isCancelled { scheduleRetry(at: next) }
            if let stuck = push.error {
                // Something failed but may work later. Pull all the same: a pull never
                // overwrites a change still queued, and the app should show fresh data.
                outcome = .failed(stuck.localizedDescription)
            }
            try await readForScreens()
            if pull != .none {
                try await pullAll(everything: pull == .everything)
            }
        } catch is CancellationError {
            outcome = .cancelled
        } catch let error as APIError {
            switch error {
            case .offline, .noAnswer: outcome = .offline
            case .unauthorized, .notLoggedIn: outcome = .unauthorized
            default: outcome = .failed(error.localizedDescription)
            }
        } catch {
            outcome = .failed(error.localizedDescription)
        }
        return await report(outcome, sent: sent)
    }

    private func report(_ outcome: SyncReport.Outcome, sent: Int) async -> SyncReport {
        let pending = (try? await store.pendingCount()) ?? 0
        return SyncReport(outcome: outcome, sent: sent, pending: pending, finishedAt: .now)
    }

    /// Pulls the profile, what changed since the last pull (or everything), the rotation, the name
    /// presets and Home.
    private func pullAll(everything: Bool) async throws {
        // Checked before each write, so a cancelled sync (log out) writes nothing more.
        let profile = try await api.send(API.me())
        try Task.checkCancellation()
        // Before the profile is stored: without it the cache is new, and a cursor from before
        // would bring only changes into it.
        let cacheIsNew = try await !store.hasProfile(profile.id)
        // Forgotten, so the same goes for the next sync if this one fails partway.
        if cacheIsNew { cursors.forgetWhatsPulled() }
        try await store.applyProfile(profile)

        let server = await api.currentCredentials?.serverURL
        let since = everything || cacheIsNew ? nil : server.flatMap { cursors.cursor(server: $0, user: profile.id) }
        let changes = try await api.send(API.changes(since: since))
        try Task.checkCancellation()
        if changes.reset {
            // The cursor was taken before this pull, so nothing changed meanwhile is missed.
            try await pullEverything()
        } else {
            try await apply(changes)
        }

        let rotation = try await api.send(API.rotationRules())
        try Task.checkCancellation()
        try await store.applyRotation(rotation)

        let presets = try await api.send(API.namePresets())
        try Task.checkCancellation()
        try await store.applyNamePresets(presets)

        let home = try await pullHome()
        try Task.checkCancellation()
        try await store.applyHome(home)

        // Kept only once everything it stands for is stored: a sync that fails before here
        // asks again from the last cursor.
        try Task.checkCancellation()
        if let server {
            cursors.set(changes.cursor, server: server, user: profile.id)
        }
    }

    /// A `/changes` answer: what was deleted, then what changed, then the lists sent whole.
    private func apply(_ changes: ChangesDTO) async throws {
        try await store.applyChanges(changes)
        if changes.refetchActivities {
            try await pullActivities()
        }
        if let gear = changes.gear {
            try Task.checkCancellation()
            try await store.applyGear(gear)
        }
        if let injuries = changes.injuries {
            // Their check-ins come in `checkIns` and `deleted` (the server's 0.66.0): those
            // cached stay, and none are fetched again.
            try Task.checkCancellation()
            try await store.applyInjuries(injuries, checkIns: [:])
        }
        // After the injuries, so a new injury's check-ins have it to go under.
        try Task.checkCancellation()
        try await store.applyCheckInChanges(changes.checkIns)
        try await applyTraining(changes)
    }

    /// Everything `/changes` covers, the usual way: after a `reset`.
    private func pullEverything() async throws {
        try await pullActivities(fresh: true)

        let measurements = try await api.send(API.measurements(limit: limits.measurements))
        try Task.checkCancellation()
        try await store.applyMeasurements(measurements, complete: measurements.count < limits.measurements)

        let days = try await api.send(API.days(limit: limits.days))
        try Task.checkCancellation()
        try await store.applyDays(days, complete: days.count < limits.days)

        let gear = try await api.send(API.gear())
        try Task.checkCancellation()
        try await store.applyGear(gear)

        // The list has each injury's latest check-in only: the rest come one injury at a time,
        // for those that may have changed.
        let injuries = try await api.send(API.injuries())
        try await pullInjuries(injuries, checkIns: try await store.injuriesNeedingCheckIns(injuries))
        try await pullTraining()
    }

    /// The newest activities, in pages, as the server has them now. Each page starts right after
    /// the last one's last activity (its `next_cursor`), so one added or deleted meanwhile never
    /// makes another come twice or go missing. Where the next page would start is kept, for the
    /// list to go on from there as it scrolls. `fresh`: the server said to start again (a `reset`:
    /// a full Strava sync may have brought older ones), so the list goes on from this pull's end,
    /// past the pages it has, whatever older pages were read before.
    private func pullActivities(fresh: Bool = false) async throws {
        var activities: [ActivityDTO] = []
        var cursor: String?
        repeat {
            let page = try await api.send(API.activities(limit: limits.activityPageSize, cursor: cursor))
            activities += page.items
            cursor = page.nextCursor
        } while cursor != nil && activities.count < limits.activities
        try Task.checkCancellation()
        try await store.applyActivities(activities, complete: cursor == nil)
        if let last = activities.last {
            try await keepOlderActivities(OlderActivities(next: cursor, last: last), unlessFurther: !fresh && cursor != nil)
        }
    }

    /// Stores the injuries, with the check-ins of those in `ids`, fetched one injury at a time.
    private func pullInjuries(_ injuries: [InjuryDTO], checkIns ids: [UUID]) async throws {
        var checkIns: [UUID: [CheckInDTO]] = [:]
        for id in ids {
            try Task.checkCancellation()
            checkIns[id] = try await api.send(API.injury(id)).checkIns ?? []
        }
        try Task.checkCancellation()
        try await store.applyInjuries(injuries, checkIns: checkIns)
    }

    /// `GET /home` in the phone's time zone, so the rotation's today is the phone's. A zone the
    /// server doesn't know (a `422`, its time zone data older than the phone's) asks again
    /// without one: the rotation then follows the server's days, which can be a day off near
    /// midnight, rather than not showing at all.
    private func pullHome() async throws -> HomeDTO {
        do {
            return try await api.send(API.home(timeZone: TimeZone.current.identifier))
        } catch APIError.http(status: 422, _) {
            return try await api.send(API.home(timeZone: nil))
        }
    }
}
