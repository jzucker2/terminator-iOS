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
        /// Activities pulled, newest first, in pages of `activityPageSize`.
        public var activities = 600
        public var activityPageSize = 200
        public var measurements = 500
        public var days = 366
        /// Tries at a queued change that keeps failing (5xx) before giving up on it. Being
        /// offline doesn't count.
        public var maxAttempts = 5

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

    private let api: APIClient
    nonisolated public let store: SyncStore
    private let limits: Limits
    private let cursors: ChangesCursors
    private var running: Task<SyncReport, Never>?
    /// The sync that callers arriving while one runs share (see ``sync(_:)``).
    private var followUp: Task<SyncReport, Never>?
    private var followUpPull = Pull.none

    /// `cursors`: where the `/changes` cursor is kept (the app's UserDefaults; in memory for tests).
    public init(api: APIClient, store: SyncStore, limits: Limits = Limits(), cursors: ChangesCursors = .inMemory()) {
        self.api = api
        self.store = store
        self.limits = limits
        self.cursors = cursors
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

    /// Replaces the workout rotation's rules (empty days remove it).
    public func setRotation(_ rules: RotationRules) async throws {
        try await store.setRotation(rules)
        kick()
    }

    @discardableResult
    public func addInjury(_ fields: InjuryFields) async throws -> UUID {
        let id = try await store.addInjury(fields)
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

    public func checkIn(_ injuryLocalID: UUID, _ fields: CheckInFields) async throws {
        try await store.checkIn(injuryLocalID, fields)
        kick()
    }

    public func deleteCheckIn(_ localID: UUID) async throws {
        try await store.deleteCheckIn(localID)
        kick()
    }

    /// Sends queued changes soon, without the caller waiting.
    private func kick() {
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
        let tasks = [running, followUp].compactMap(\.self)
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            _ = await task.value
        }
    }

    private func syncOnce(pull: Pull) async -> SyncReport {
        var outcome = SyncReport.Outcome.succeeded
        var sent = 0
        do {
            let push = try await pushPending()
            sent = push.sent
            if let stuck = push.error {
                // Something failed but may work later. Pull all the same: a pull never
                // overwrites a change still queued, and the app should show fresh data.
                outcome = .failed(stuck.localizedDescription)
            }
            if pull != .none {
                try await pullAll(everything: pull == .everything)
            }
        } catch is CancellationError {
            outcome = .cancelled
        } catch let error as APIError {
            switch error {
            case .offline: outcome = .offline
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

    /// Sends the outbox, oldest first, so changes reach the server in the order they were made.
    ///
    /// - Offline, or the login gone: stops, and throws.
    /// - An error that may pass (a 5xx, a 429): stops, keeping the change for next time, and
    ///   returns the error. After `maxAttempts` such failures the change is given up on, so one
    ///   bad change can't hold up the rest forever.
    /// - Refused for good (a 422): the change is undone and reported, and the rest are sent.
    private func pushPending() async throws -> PushResult {
        do {
            let result = try await sendQueued()
            await store.endSending()
            return result
        } catch {
            await store.endSending()
            throw error
        }
    }

    /// How sending the outbox went.
    private struct PushResult {
        var sent: Int
        /// What stopped it, when it may pass.
        var error: APIError?
    }

    /// Each operation is marked as being sent (``SyncStore/beginSending(_:)``) until the next one
    /// is, or the push ends.
    ///
    /// A change refused for good, or given up on, is undone here only as far as the cache knows:
    /// the server's values come back with a pull of it, and nothing changed there for `/changes`
    /// to send. So each refusal forgets the cursor at once, and the next pull, in this sync or
    /// after a restart, is a `reset`, which pulls everything. Refusals are rare.
    private func sendQueued() async throws -> PushResult {
        var sent = 0
        for queued in try await store.pendingOperations() {
            try Task.checkCancellation()
            guard let operation = try await store.beginSending(queued.id) else { continue }
            do {
                let outcome = try await send(operation)
                try await store.complete(queued.id, outcome: outcome)
                sent += 1
            } catch let error as APIError where error.isOffline || error == .unauthorized || error == .notLoggedIn {
                throw error
            } catch let error as APIError where error.isRetryable {
                if queued.attempts + 1 >= limits.maxAttempts {
                    try await store.fail(
                        queued.id, message: "gave up after \(limits.maxAttempts) tries (\(error.localizedDescription))"
                    )
                    cursors.forgetAll()
                    continue
                }
                try await store.recordAttempt(queued.id, error: error.localizedDescription)
                return PushResult(sent: sent, error: error)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A rename or edit of an activity the server no longer has (deleted on Strava or
                // the web): the row goes now. A pull keeps it while the change is queued, and
                // `/changes` lists a deletion only once, so nothing else would remove it.
                try await store.fail(queued.id, message: error.localizedDescription, activityGone: Self.isNotFound(error))
                cursors.forgetAll()
            }
        }
        return PushResult(sent: sent, error: nil)
    }

    private static func isNotFound(_ error: any Error) -> Bool {
        if case APIError.http(status: 404, _) = error { return true }
        return false
    }

    private func send(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .renameActivity(id, name, onStrava, preset):
            let rename = ActivityRename(name: name, strava: onStrava, preset: preset ?? false)
            let dto = try await api.send(API.renameActivity(id, rename))
            return .renamed(dto)
        case let .editActivity(id, edit):
            return .edited(try await api.send(API.editActivity(id, edit)))
        case let .deleteMeasurement(localID, remoteID):
            do {
                _ = try await api.send(API.deleteMeasurement(remoteID))
            } catch APIError.http(status: 404, _) {
                // Already gone there: that's what we wanted.
            }
            return .deletedMeasurement(localID: localID)
        case let .deleteDay(day):
            do {
                _ = try await api.send(API.deleteDay(day))
            } catch APIError.http(status: 404, _) {}
            return .deletedDay(day)
        case let .updateGear(id, change):
            return .gearUpdated(try await api.send(API.updateGear(id, change)))
        case let .setRotation(rules):
            // It replaces the rules whole, so a second try after a lost answer stores the same.
            return .rotationSet(try await api.send(API.setRotationRules(rules)))
        default:
            return try await sendInjury(operation)
        }
    }

    /// A change to an injury or check-in. The server ids are looked up as it's sent: an injury
    /// added offline has one only once its add has been sent, just before.
    private func sendInjury(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addInjury(localID, fields):
            // Its local id is its client id: if an earlier try was stored and its answer lost,
            // the server answers with that one rather than adding another.
            return .injuryAdded(localID: localID, try await api.send(API.addInjury(fields, clientID: localID)))
        case let .updateInjury(localID, fields):
            guard let remote = try await store.injuryRemoteID(localID) else { return .skipped }
            return .injuryUpdated(localID: localID, try await api.send(API.updateInjury(remote, fields)))
        case let .deleteInjury(localID):
            if let remote = try await store.injuryRemoteID(localID) {
                do {
                    _ = try await api.send(API.deleteInjury(remote))
                } catch APIError.http(status: 404, _) {}
            }
            return .injuryDeleted(localID: localID)
        default:
            return try await sendCheckIn(operation)
        }
    }

    private func sendCheckIn(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addCheckIn(injuryLocalID, localID, fields):
            guard let remote = try await store.injuryRemoteID(injuryLocalID) else {
                throw InjuryRules.Problem(message: "its injury isn't on the server")
            }
            return .checkInAdded(localID: localID, try await api.send(API.addCheckIn(remote, fields, clientID: localID)))
        case let .deleteCheckIn(injuryLocalID, localID):
            if let injury = try await store.injuryRemoteID(injuryLocalID), let checkIn = try await store.checkInRemoteID(localID) {
                do {
                    _ = try await api.send(API.deleteCheckIn(injury, checkIn))
                } catch APIError.http(status: 404, _) {}
            }
            return .checkInDeleted(localID: localID)
        default:
            return .skipped
        }
    }

    /// Pulls the profile, what changed since the last pull (or everything), the rotation and Home.
    private func pullAll(everything: Bool) async throws {
        // Checked before each write, so a cancelled sync (log out) writes nothing more.
        let profile = try await api.send(API.me())
        try Task.checkCancellation()
        // Before the profile is stored: without it the cache is new, and a cursor from before
        // would bring only changes into it.
        let cacheIsNew = try await !store.hasProfile(profile.id)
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
            // The answer doesn't say which injury's check-ins changed (one deleted from an
            // injury that's over, say), so each one's are fetched again.
            try await pullInjuries(injuries, checkIns: injuries.filter { $0.lastCheckIn != nil }.map(\.id))
        }
    }

    /// Everything `/changes` covers, the usual way: after a `reset`.
    private func pullEverything() async throws {
        try await pullActivities()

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
    }

    /// The newest activities, in pages, as the server has them now.
    private func pullActivities() async throws {
        var activities: [ActivityDTO] = []
        var total = 0
        repeat {
            let page = try await api.send(API.activities(limit: limits.activityPageSize, offset: activities.count))
            activities += page.items
            total = page.total
            if page.items.isEmpty { break }
        } while activities.count < min(total, limits.activities)
        try Task.checkCancellation()
        try await store.applyActivities(activities, complete: activities.count >= total)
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
