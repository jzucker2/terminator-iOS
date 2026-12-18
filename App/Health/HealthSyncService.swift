import Foundation
import HealthKit
import TerminatorKit

/// Reads Apple Health and sends it to the server (`POST /apple-health/samples`):
///
/// - **Measurements** (weight, waist, ...) with an anchored query per type, so each upload
///   sends only what's new since the last one, plus what was deleted in Health. The anchors are
///   saved only after the server took the upload, so an upload that fails offline is simply
///   sent again next time: Health itself is the queue.
/// - **Daily totals** (steps, distance, ...) for the last week, as Health sums them per day.
///   The server replaces a day sent again, so sending a week each time catches late watch syncs.
///
/// Only the groups the user has on (``HealthSyncChoices``) are read, watched and sent; a group
/// switched off keeps its anchors, so it carries on where it stopped when it's back on.
///
/// An actor: queries and uploads run off the main thread. HealthKit's background delivery wakes
/// the app when new samples arrive (see ``startObserving(_:onChange:)``).
actor HealthSyncService {
    private let store = HKHealthStore()
    private let api: APIClient
    private let defaults = UserDefaults.standard
    /// The observer queries running, and the types they watch, so they can be stopped.
    private var observers: [HKObserverQuery] = []
    private var observedTypes: [HKSampleType] = []
    private var uploading: Task<HealthUploadSummary, any Error>?
    /// The groups that upload sends.
    private var uploadingGroups: Set<HealthSyncGroup> = []
    /// Goes up with each ``reset()``: an upload waiting its turn across one sends nothing.
    private var resets = 0

    private static let connectedKey = "health.connected"
    private static let anchorPrefix = "health.anchor."
    private static let daysToSend = 7

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    init(api: APIClient) {
        self.api = api
    }

    /// Whether the user has been asked (HealthKit never says whether reading was allowed).
    nonisolated var isConnected: Bool {
        UserDefaults.standard.bool(forKey: Self.connectedKey)
    }

    // MARK: Types

    private static func quantityType(_ identifier: String) -> HKQuantityType {
        HKQuantityType(HKQuantityTypeIdentifier(rawValue: identifier))
    }

    private static var measurementTypes: [(HealthMeasurementKind, HKQuantityType)] {
        HealthMeasurementKind.allCases.map { ($0, quantityType($0.healthKitIdentifier)) }
    }

    private static var dailyTypes: [(DailyTotalKind, HKQuantityType)] {
        DailyTotalKind.allCases.compactMap { kind in
            kind.healthKitIdentifier.map { (kind, quantityType($0)) }
        }
    }

    /// What the groups read: only these are asked for, so a group switched off isn't.
    private static func readTypes(_ groups: [HealthSyncGroup]) -> Set<HKObjectType> {
        var types = Set<HKObjectType>()
        for group in groups {
            types.formUnion(group.healthKitIdentifiers.map(quantityType))
            if group.readsWorkouts { types.insert(HKObjectType.workoutType()) }
        }
        return types
    }

    /// What the groups' observers watch.
    private static func watchedTypes(_ groups: [HealthSyncGroup]) -> [HKSampleType] {
        groups.flatMap(\.healthKitIdentifiers).map(quantityType)
    }

    /// The HealthKit unit for one of the server's unit names.
    private static func unit(_ name: String) -> HKUnit {
        switch name {
        case "kg": .gramUnit(with: .kilo)
        case "m": .meter()
        case "fraction": .percent()  // HealthKit's percent is 0 to 1
        case "kcal": .kilocalorie()
        default: .count()
        }
    }

    // MARK: Permission

    /// Asks to read the groups' types. Health asks only about types not asked about before, so
    /// a group switched on later is asked for then.
    func requestAuthorization(for groups: [HealthSyncGroup]) async throws {
        let types = Self.readTypes(groups)
        guard !types.isEmpty else { return }
        try await store.requestAuthorization(toShare: [], read: types)
        defaults.set(true, forKey: Self.connectedKey)
    }

    /// Forgets the anchors (on log out), so the next login sends everything again. An upload
    /// under way is stopped first: finishing later, it would save its anchors after this.
    func reset() async {
        resets += 1
        if let uploading {
            uploading.cancel()
            _ = try? await uploading.value
        }
        for (kind, _) in Self.measurementTypes {
            defaults.removeObject(forKey: Self.anchorPrefix + kind.rawValue)
        }
    }

    // MARK: Background delivery

    /// Watches the groups' types for new samples, and asks HealthKit to wake the app for them (at
    /// most hourly), in place of what was watched before. Call at launch: observer queries don't
    /// survive the app being terminated.
    func startObserving(_ groups: [HealthSyncGroup], onChange: @escaping @Sendable () async -> Void) async {
        guard isConnected else { return }
        let types = Self.watchedTypes(groups)
        guard types != observedTypes else { return }
        // Everything up to the first wait is done at once: another call arriving during a wait
        // (the actor lets it in) then sees what's watched now, and doesn't start the same again.
        let dropped = observedTypes.filter { !types.contains($0) }
        observers.forEach(store.stop)
        observers = []
        observedTypes = types
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else {
                    completion()
                    return
                }
                let done = UncheckedSendable(completion)
                Task {
                    await onChange()
                    done.value()
                }
            }
            store.execute(query)
            observers.append(query)
        }
        // Each checked again as it comes: a later call during these waits may have changed what's
        // watched, and delivery mustn't be left on for a type nobody watches, or off for one watched.
        for type in dropped where !observedTypes.contains(type) {
            try? await store.disableBackgroundDelivery(for: type)
        }
        for type in types where observedTypes.contains(type) {
            try? await store.enableBackgroundDelivery(for: type, frequency: .hourly)
        }
    }

    /// Stops watching, and HealthKit waking the app, for every type watched.
    func stopObserving() async {
        let dropped = observedTypes
        observers.forEach(store.stop)
        observers = []
        observedTypes = []  // before the waits, as in startObserving
        for type in dropped where !observedTypes.contains(type) {
            try? await store.disableBackgroundDelivery(for: type)
        }
    }

    // MARK: Uploading

    /// Sends what's new in the groups switched on (``HealthSyncChoices``, as saved when it
    /// starts, so a switch changed while it waits counts). Several callers at once (each observer
    /// fires) share one upload, if it sends every group switched on; otherwise they wait for it to
    /// end, then send their own (a group just switched on mustn't be left out, nor another's
    /// result taken as theirs). One waiting across a log out or reset sends nothing.
    func upload() async throws -> HealthUploadSummary {
        let generation = resets
        while let running = uploading {
            if uploadingGroups.isSuperset(of: HealthSyncChoices.saved().sending) {
                return try await running.value
            }
            do {
                _ = try await running.value
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Its own failure, reported to its own caller: this one sends its groups next.
            }
            guard resets == generation else { throw CancellationError() }  // logged out meanwhile
            if uploading == running { uploading = nil }
        }
        let groups = HealthSyncChoices.saved().sending
        guard !groups.isEmpty else { throw CancellationError() }  // all switched off meanwhile
        let task = Task { try await performUpload(groups) }
        uploading = task
        uploadingGroups = Set(groups)
        defer { if uploading == task { uploading = nil } }
        return try await task.value
    }

    private func performUpload(_ groups: [HealthSyncGroup]) async throws -> HealthUploadSummary {
        var upload = HealthUpload()
        var anchors: [String: HKQueryAnchor] = [:]
        // A group off isn't read: its anchors stay as they were, for when it's back on.
        for (kind, type) in Self.measurementTypes where groups.contains(.measurements) {
            let descriptor = HKAnchoredObjectQueryDescriptor(
                predicates: [.quantitySample(type: type)], anchor: loadAnchor(kind.rawValue)
            )
            let result = try await descriptor.result(for: store)
            let unit = Self.unit(kind.storedUnit)
            upload.samples += result.addedSamples.map { sample in
                HealthSampleUpload(
                    id: sample.uuid.uuidString, type: kind.rawValue, value: sample.quantity.doubleValue(for: unit),
                    unit: kind.storedUnit, date: sample.startDate, sourceName: sample.sourceRevision.source.name
                )
            }
            upload.deleted += result.deletedObjects.map(\.uuid.uuidString)
            anchors[kind.rawValue] = result.newAnchor
        }
        if groups.contains(.dailyTotals) {
            upload.daily = try await dailyTotals()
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
        for (key, anchor) in anchors {
            saveAnchor(anchor, for: key)
        }
        summary.finishedAt = .now
        return summary
    }

    /// The last week's totals per day, as Health counts them (overlaps between phone and watch
    /// removed), plus running steps: the steps inside each day's running workouts.
    private func dailyTotals() async throws -> [DailyTotalUpload] {
        let calendar = Calendar.current
        let end = Date.now
        let start = calendar.date(
            byAdding: .day, value: -(Self.daysToSend - 1), to: calendar.startOfDay(for: end)
        ) ?? end
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        var totals: [DailyTotalUpload] = []
        var daysWithSteps: Set<DayKey> = []
        for (kind, type) in Self.dailyTypes {
            let descriptor = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: range), options: .cumulativeSum,
                anchorDate: start, intervalComponents: DateComponents(day: 1)
            )
            let collection = try await descriptor.result(for: store)
            for statistics in collection.statistics() {
                guard let sum = statistics.sumQuantity() else { continue }
                let day = DayKey(date: statistics.startDate, calendar: calendar)
                totals.append(DailyTotalUpload(
                    type: kind.rawValue, date: day, value: sum.doubleValue(for: Self.unit(kind.uploadUnit)),
                    unit: kind.uploadUnit
                ))
                if kind == .steps { daysWithSteps.insert(day) }
            }
        }
        // Running steps are extra: if they can't be read, send the rest without them, rather
        // than zeros (which would be wrong) or nothing at all.
        let running: [DayKey: Double]
        do {
            running = try await runningSteps(from: start, to: end, calendar: calendar)
        } catch {
            Log.health.error("Couldn't read running workouts: \(error.localizedDescription, privacy: .public)")
            return totals
        }
        for day in daysWithSteps {
            // 0 on days without a run, so the server can work out walking steps for them.
            totals.append(DailyTotalUpload(type: DailyTotalKind.runningSteps.rawValue, date: day,
                                           value: running[day] ?? 0, unit: "count"))
        }
        return totals
    }

    private func runningSteps(from start: Date, to end: Date, calendar: Calendar) async throws -> [DayKey: Double] {
        let runs = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running),  // workouts, not their activities
            HKQuery.predicateForSamples(withStart: start, end: end)
        ])
        let workouts = try await HKSampleQueryDescriptor(predicates: [.workout(runs)], sortDescriptors: [])
            .result(for: store)
        let steps = Self.quantityType(DailyTotalKind.steps.healthKitIdentifier ?? "")
        var byDay: [DayKey: Double] = [:]
        for workout in workouts {
            let during = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate)
            let statistics = try await HKStatisticsQueryDescriptor(
                predicate: .quantitySample(type: steps, predicate: during), options: .cumulativeSum
            ).result(for: store)
            let count = statistics?.sumQuantity()?.doubleValue(for: .count()) ?? 0
            byDay[DayKey(date: workout.startDate, calendar: calendar), default: 0] += count
        }
        return byDay
    }

    // MARK: Anchors

    private func loadAnchor(_ key: String) -> HKQueryAnchor? {
        guard let data = defaults.data(forKey: Self.anchorPrefix + key) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private func saveAnchor(_ anchor: HKQueryAnchor, for key: String) {
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true) {
            defaults.set(data, forKey: Self.anchorPrefix + key)
        }
    }
}

/// HealthKit's observer completion handler isn't `Sendable`, but HealthKit allows calling it
/// from any thread once the work is done.
private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
