import Foundation

/// How a sync went.
public struct SyncReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case succeeded
        /// The server couldn't be reached. Queued changes wait for the next try.
        case offline
        /// The login stopped working.
        case unauthorized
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
/// thread. Only one sync runs at a time.
public actor SyncEngine {
    public struct Limits: Sendable {
        /// Activities pulled, newest first, in pages of `activityPageSize`.
        public var activities = 600
        public var activityPageSize = 200
        public var measurements = 500
        public var days = 366

        public init() {}
    }

    private let api: APIClient
    nonisolated public let store: SyncStore
    private let limits: Limits
    private var running: Task<SyncReport, Never>?

    public init(api: APIClient, store: SyncStore, limits: Limits = Limits()) {
        self.api = api
        self.store = store
        self.limits = limits
    }

    // MARK: Changes from the app (cache first, then the server)

    public func renameActivity(_ id: UUID, to name: String, onStrava: Bool) async throws {
        try await store.renameActivity(id, to: name, onStrava: onStrava)
        kick()
    }

    public func addMeasurement(kind: HealthMeasurementKind, value: Double, unit: String, at date: Date) async throws {
        let stored = kind.toStoredUnit(value: value, from: unit)
        let body = MeasurementCreate(kind: kind.rawValue, value: value, unit: unit, measuredAt: date)
        try await store.addMeasurement(body, storedValue: stored, storedUnit: kind.storedUnit)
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

    /// Sends queued changes soon, without the caller waiting.
    private func kick() {
        Task(priority: .utility) { await self.sync(pull: false) }
    }

    // MARK: Syncing

    /// Sends queued changes, then (with `pull`) fetches the server's current data. If a sync is
    /// already running, waits for it first, then runs its own: a change queued, or a network
    /// that came back, after that sync started is always seen.
    @discardableResult
    public func sync(pull: Bool = true) async -> SyncReport {
        while let running {
            _ = await running.value
        }
        // The task clears `running` itself, on this actor, as its last step: so a waiter that
        // wakes up sees it gone rather than spinning on a finished task.
        let task = Task(priority: .utility) { () -> SyncReport in
            let report = await syncOnce(pull: pull)
            running = nil
            return report
        }
        running = task
        return await task.value
    }

    private func syncOnce(pull: Bool) async -> SyncReport {
        var sent = 0
        var outcome: SyncReport.Outcome
        do {
            sent = try await pushPending()
            if pull {
                try await pullAll()
            }
            outcome = .succeeded
        } catch let error as APIError {
            switch error {
            case .offline: outcome = .offline
            case .unauthorized, .notLoggedIn: outcome = .unauthorized
            default: outcome = .failed(error.localizedDescription)
            }
        } catch {
            outcome = .failed(error.localizedDescription)
        }
        let pending = (try? await store.pendingCount()) ?? 0
        return SyncReport(outcome: outcome, sent: sent, pending: pending, finishedAt: .now)
    }

    /// Sends the outbox, oldest first. Stops at the first change that may work later (offline,
    /// a 5xx), so changes reach the server in the order they were made. A change refused for
    /// good is undone and reported.
    private func pushPending() async throws -> Int {
        var sent = 0
        for queued in try await store.pendingOperations() {
            do {
                let outcome = try await send(queued.operation)
                try await store.complete(queued.id, outcome: outcome)
                sent += 1
            } catch let error as APIError where error.isRetryable {
                try await store.recordAttempt(queued.id, error: error.localizedDescription)
                throw error
            } catch let error as APIError where error == .unauthorized || error == .notLoggedIn {
                throw error
            } catch {
                try await store.fail(queued.id, message: error.localizedDescription)
            }
        }
        return sent
    }

    private func send(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .renameActivity(id, name, onStrava):
            let dto = try await api.send(API.renameActivity(id, ActivityRename(name: name, strava: onStrava)))
            return .renamed(dto)
        case let .createMeasurement(localID, body):
            let dto = try await api.send(API.addMeasurement(body))
            return .created(localID: localID, dto)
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
        }
    }

    private func pullAll() async throws {
        let profile = try await api.send(API.me())
        try await store.applyProfile(profile)

        var activities: [ActivityDTO] = []
        var total = 0
        repeat {
            let page = try await api.send(API.activities(limit: limits.activityPageSize, offset: activities.count))
            activities += page.items
            total = page.total
            if page.items.isEmpty { break }
        } while activities.count < min(total, limits.activities)
        try await store.applyActivities(activities, complete: activities.count >= total)

        let measurements = try await api.send(API.measurements(limit: limits.measurements))
        try await store.applyMeasurements(measurements, complete: measurements.count < limits.measurements)

        let days = try await api.send(API.days(limit: limits.days))
        try await store.applyDays(days, complete: days.count < limits.days)
    }
}
