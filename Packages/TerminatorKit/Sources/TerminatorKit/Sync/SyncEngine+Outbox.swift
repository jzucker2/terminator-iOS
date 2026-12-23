import Foundation

// Sending the outbox: each queued change in order, and what to do when one fails.
extension SyncEngine {
    /// Sends the outbox, oldest first, so changes reach the server in the order they were made.
    ///
    /// - Offline, or the login gone: stops, and throws.
    /// - An error that may pass (a 5xx, a 429): stops, keeping the change, and returns the error.
    ///   The change waits before its next try (``Limits/retryWaits``), and the ones after it
    ///   wait behind it, in order. After `maxAttempts` such failures it's given up on, so one bad
    ///   change can't hold up the rest forever. An add deleted here since is set aside instead: the
    ///   server may have stored it, and only its delete makes sure it's gone. Both stay, tried
    ///   after each longest wait, and hold nothing up.
    /// - A change still waiting: stops there, unless `sendingWaiting` (pull to refresh).
    /// - Refused for good (a 422): the change is undone and reported, and the rest are sent.
    func pushPending(sendingWaiting: Bool) async throws -> PushResult {
        do {
            let result = try await sendQueued(sendingWaiting: sendingWaiting)
            await store.endSending()
            return result
        } catch {
            await store.endSending()
            throw error
        }
    }

    /// How sending the outbox went.
    struct PushResult {
        var sent: Int
        /// What stopped it, when it may pass.
        var error: APIError?
        /// When the change it stopped at may be tried again.
        var nextTry: Date?
    }

    /// Each operation is marked as being sent (``SyncStore/beginSending(_:)``) until the next one
    /// is, or the push ends.
    ///
    /// A change refused for good, or given up on, is undone here only as far as the cache knows:
    /// the server's values come back with a pull of it, and nothing changed there for `/changes`
    /// to send. So each refusal forgets the cursor at once, and the next pull, in this sync or
    /// after a restart, is a `reset`, which pulls everything. Refusals are rare.
    private func sendQueued(sendingWaiting: Bool) async throws -> PushResult {
        var sent = 0
        var aside = SetAside()
        for queued in try await store.pendingOperations() where !aside.holds(queued.operation) {
            try Task.checkCancellation()
            if !sendingWaiting, let next = queued.nextAttemptAt, next > now() {
                guard queued.attempts >= limits.maxAttempts else {
                    return PushResult(sent: sent, error: nil, nextTry: aside.earliest(with: next))
                }
                aside.add(queued.operation, until: next)
                continue
            }
            guard let operation = try await store.beginSending(queued.id) else { continue }
            do {
                let outcome = try await send(operation)
                try await store.complete(queued.id, outcome: outcome)
                sent += 1
            } catch let error as APIError where error.isOffline || error == .unauthorized || error == .notLoggedIn {
                if error.neverArrived { try await store.recordNeverArrived(queued.id) }
                throw error
            } catch let error as APIError where error.isRetryable {
                if let next = try await keep(queued, after: error, aside: &aside) {
                    return PushResult(sent: sent, error: error, nextTry: next)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A rename or edit of an activity the server no longer has (deleted on Strava or
                // the web): the row goes now. A pull keeps it while the change is queued, and
                // `/changes` lists a deletion only once, so nothing else would remove it.
                try await store.fail(
                    queued.id, message: error.localizedDescription, activityGone: Self.isStatus(404, error),
                    notStored: Self.isStatus(422, error)
                )
                cursors.forgetWhatsPulled()
            }
        }
        return PushResult(sent: sent, error: nil, nextTry: aside.next)
    }

    /// After an error that may pass: returns when to go on, or nil when the rest needn't wait for
    /// it (given up on, or set aside).
    private func keep(_ queued: QueuedOperation, after error: APIError, aside: inout SetAside) async throws -> Date? {
        let next = now() + limits.retryWait(afterFailedTries: queued.attempts + 1)
        guard queued.attempts + 1 >= limits.maxAttempts else {
            try await store.recordAttempt(queued.id, error: error.localizedDescription, nextAttemptAt: next)
            return aside.earliest(with: next)
        }
        let isGivenUp = try await store.giveUp(
            queued.id, message: "gave up after \(limits.maxAttempts) tries (\(error.localizedDescription))",
            error: error.localizedDescription, nextAttemptAt: next
        )
        if isGivenUp { cursors.forgetWhatsPulled() } else { aside.add(queued.operation, until: next) }
        return nil
    }

    /// Adds that keep failing whose delete is queued: passed over with it, and the rest are sent.
    private struct SetAside {
        private var ids: Set<UUID> = []
        private(set) var next: Date?

        mutating func add(_ operation: OutboxOperation, until next: Date) {
            if let id = operation.adds { ids.insert(id) }
            self.next = earliest(with: next)
        }

        func holds(_ operation: OutboxOperation) -> Bool { operation.deletes.map(ids.contains) ?? false }

        func earliest(with date: Date) -> Date { next.map { min($0, date) } ?? date }
    }

    /// Sends again once the change the push stopped at may be tried, while the app runs: a
    /// launch, coming back to the app or the network returning sync anyway. One at a time, the
    /// latest replacing any before it.
    func scheduleRetry(at next: Date) {
        retry?.cancel()
        let wait = max(next.timeIntervalSince(now()), 0)
        retry = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            await self?.syncAfterWait()
        }
    }

    /// Checked on this actor, then started in the same step: `cancelSyncs` either cancels the
    /// wait first, so nothing starts, or finds the sync running, and cancels and awaits it.
    private func syncAfterWait() async {
        guard !Task.isCancelled else { return }
        await sync()  // a pull too: it may find that the add being tried was stored
    }

    private static func isStatus(_ status: Int, _ error: any Error) -> Bool {
        if case APIError.http(status: status, _) = error { return true }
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
        case .addMeasurement, .deleteMeasurement:
            return try await sendMeasurement(operation)
        case let .deleteDay(day):
            do {
                _ = try await api.send(API.deleteDay(day))
            } catch APIError.http(status: 404, _) {}
            return .deletedDay(day)
        case .updateGear, .setRotation, .updatePreferences, .changeNamePresets:
            return try await sendSetting(operation)
        case .addExercise, .updateExercise, .deleteExercise:
            return try await sendExercise(operation)
        case .addWorkout, .updateWorkout, .deleteWorkout:
            return try await sendWorkout(operation)
        case .addRoutine, .updateRoutine, .deleteRoutine:
            return try await sendRoutine(operation)
        default:
            return try await sendInjury(operation)
        }
    }

    private func sendMeasurement(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addMeasurement(localID, measurement):
            return .measurementAdded(localID: localID, try await api.send(API.addMeasurement(measurement, clientID: localID)))
        case let .deleteMeasurement(localID, remoteID):
            // As it is now: an add sent since it was deleted may have made another.
            if let remote = try await store.measurementRemoteID(localID) ?? remoteID {
                do {
                    _ = try await api.send(API.deleteMeasurement(remote))
                } catch APIError.http(status: 404, _) {
                    // Already gone there: that's what we wanted.
                }
            }
            return .deletedMeasurement(localID: localID)
        default:
            return .skipped  // not a measurement: `send` passes only these here
        }
    }

    /// A change to gear's settings, the rotation, a preference or the name presets. Each sets
    /// values or replaces a list whole, so a second try after a lost answer stores the same.
    private func sendSetting(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .updateGear(id, change):
            return .gearUpdated(try await api.send(API.updateGear(id, change)))
        case let .setRotation(rules):
            return .rotationSet(try await api.send(API.setRotationRules(store.rotationToSend(rules))))
        case let .updatePreferences(update):
            return .preferencesUpdated(try await api.send(API.updatePreferences(update)))
        case let .changeNamePresets(change):
            let endpoint = change.names.isEmpty
                ? API.removeNamePresets(sport: change.sport)
                : API.setNamePresets(sport: change.sport, names: change.names)
            return .namePresetsChanged(try await api.send(endpoint))
        default:
            return .skipped  // not a setting: `send` passes only these here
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
}
