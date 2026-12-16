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

    private let api: APIClient
    nonisolated public let store: SyncStore
    private let limits: Limits
    private var running: Task<SyncReport, Never>?
    /// The sync that callers arriving while one runs share (see ``sync(pull:)``).
    private var followUp: Task<SyncReport, Never>?
    private var followUpPulls = false

    public init(api: APIClient, store: SyncStore, limits: Limits = Limits()) {
        self.api = api
        self.store = store
        self.limits = limits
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

    /// Sends queued changes, then (with `pull`) fetches the server's current data.
    ///
    /// One sync runs at a time. A caller that arrives while one runs waits for a single follow-up
    /// sync, shared with every other caller that arrives meanwhile (pulling if any of them asked
    /// to). So a change queued after a sync started is always sent, and ten callers at once
    /// (each Health observer, say) cost two syncs, not ten.
    @discardableResult
    public func sync(pull: Bool = true) async -> SyncReport {
        // Joining the follow-up comes first: between the running sync ending and its follow-up
        // starting, `running` is nil, and starting another sync then would run two at once.
        if let followUp {
            followUpPulls = followUpPulls || pull
            return await followUp.value
        }
        guard let previous = running else {
            return await run(pull: pull)
        }
        followUpPulls = followUpPulls || pull
        let task = Task(priority: .utility) { () -> SyncReport in
            _ = await previous.value
            followUp = nil
            let pulls = followUpPulls
            followUpPulls = false
            guard !Task.isCancelled else { return await report(.cancelled, sent: 0) }
            return await run(pull: pulls)
        }
        followUp = task
        return await task.value
    }

    /// Starts a sync now. Only called when none is running.
    private func run(pull: Bool) async -> SyncReport {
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

    private func syncOnce(pull: Bool) async -> SyncReport {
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
            if pull {
                try await pullAll()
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
    private func pushPending() async throws -> (sent: Int, error: APIError?) {
        do {
            let result = try await sendQueued()
            await store.endSending()
            return result
        } catch {
            await store.endSending()
            throw error
        }
    }

    /// Each operation is marked as being sent (``SyncStore/beginSending(_:)``) until the next one
    /// is, or the push ends.
    private func sendQueued() async throws -> (sent: Int, error: APIError?) {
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
                    continue
                }
                try await store.recordAttempt(queued.id, error: error.localizedDescription)
                return (sent, error)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try await store.fail(queued.id, message: error.localizedDescription)
            }
        }
        return (sent, nil)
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

    private func pullAll() async throws {
        // Checked before each write, so a cancelled sync (log out) writes nothing more.
        let profile = try await api.send(API.me())
        try Task.checkCancellation()
        try await store.applyProfile(profile)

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
        var checkIns: [UUID: [CheckInDTO]] = [:]
        for id in try await store.injuriesNeedingCheckIns(injuries) {
            try Task.checkCancellation()
            checkIns[id] = try await api.send(API.injury(id)).checkIns ?? []
        }
        try Task.checkCancellation()
        try await store.applyInjuries(injuries, checkIns: checkIns)

        let rotation = try await pullRotation()
        try Task.checkCancellation()
        try await store.applyRotation(rotation)

        let home = try await pullHome()
        try Task.checkCancellation()
        try await store.applyHome(home)
    }

    /// The rotation's rules, or nil from a server without them (a 404).
    private func pullRotation() async throws -> RotationRules? {
        do {
            return try await api.send(API.rotationRules())
        } catch APIError.http(status: 404, _) {
            return nil
        }
    }

    /// `GET /home` in the phone's time zone, so the rotation's today is the phone's; or nil from
    /// a server older than its 0.52.0, which answers 404: Home then shows nothing from it, rather
    /// than the sync failing. A zone the server doesn't know (a `422`, its time zone data older
    /// than the phone's) asks again without one: the rotation then follows the server's days,
    /// which can be a day off near midnight, rather than not showing at all.
    private func pullHome() async throws -> HomeDTO? {
        do {
            do {
                return try await api.send(API.home(timeZone: TimeZone.current.identifier))
            } catch APIError.http(status: 422, _) {
                return try await api.send(API.home(timeZone: nil))
            }
        } catch APIError.http(status: 404, _) {
            return nil
        }
    }
}
