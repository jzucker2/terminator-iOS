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
/// An actor: queries and uploads run off the main thread. HealthKit's background delivery wakes
/// the app when new samples arrive (see ``startObserving(onChange:)``).
actor HealthSyncService {
    private let store = HKHealthStore()
    private let api: APIClient
    private let defaults = UserDefaults.standard
    private var observing = false
    private var uploading: Task<HealthUploadSummary, any Error>?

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

    private static var readTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>(measurementTypes.map(\.1))
        types.formUnion(dailyTypes.map(\.1))
        types.insert(HKObjectType.workoutType())
        return types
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

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
        defaults.set(true, forKey: Self.connectedKey)
    }

    /// Forgets the anchors (on log out), so the next login sends everything again. An upload
    /// under way is stopped first: finishing later, it would save its anchors after this.
    func reset() async {
        if let uploading {
            uploading.cancel()
            _ = try? await uploading.value
        }
        for (kind, _) in Self.measurementTypes {
            defaults.removeObject(forKey: Self.anchorPrefix + kind.rawValue)
        }
    }

    // MARK: Background delivery

    /// Watches each type for new samples, and asks HealthKit to wake the app for them (at most
    /// hourly). Call at launch: observer queries don't survive the app being terminated.
    func startObserving(onChange: @escaping @Sendable () async -> Void) async {
        guard isConnected, !observing else { return }
        observing = true
        let types = Self.measurementTypes.map(\.1) + Self.dailyTypes.map(\.1)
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
            try? await store.enableBackgroundDelivery(for: type, frequency: .hourly)
        }
    }

    // MARK: Uploading

    /// Sends what's new. Several callers at once (each observer fires) share one upload.
    func upload() async throws -> HealthUploadSummary {
        if let uploading {
            return try await uploading.value
        }
        let task = Task { try await performUpload() }
        uploading = task
        defer { uploading = nil }
        return try await task.value
    }

    private func performUpload() async throws -> HealthUploadSummary {
        var upload = HealthUpload()
        var anchors: [String: HKQueryAnchor] = [:]
        for (kind, type) in Self.measurementTypes {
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
        upload.daily = try await dailyTotals()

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
