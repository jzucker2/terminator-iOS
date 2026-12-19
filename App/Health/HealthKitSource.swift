import Foundation
import HealthKit
import Synchronization
import TerminatorKit

/// Apple Health's calls for ``HealthSync``, which decides what's read, watched and sent: this
/// only asks HealthKit, so all the rest is tested on the Mac against `FakeHealthSource`.
final class HealthKitSource: HealthSource {
    private let store = HKHealthStore()
    /// The observer queries running, so they can be stopped.
    private let observers = Mutex<[HKObserverQuery]>([])

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private static func quantityType(_ identifier: String) -> HKQuantityType {
        HKQuantityType(HKQuantityTypeIdentifier(rawValue: identifier))
    }

    private static func dailyTypes(_ kinds: Set<DailyTotalKind>) -> [(DailyTotalKind, HKQuantityType)] {
        DailyTotalKind.allCases.filter(kinds.contains).compactMap { kind in
            kind.healthKitIdentifier.map { (kind, quantityType($0)) }
        }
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

    func requestAuthorization(for kinds: [HealthSyncKind]) async throws {
        var types = Set<HKObjectType>()
        for kind in kinds {
            types.formUnion(kind.healthKitIdentifiers.map(Self.quantityType))
            if kind.readsWorkouts { types.insert(HKObjectType.workoutType()) }
        }
        guard !types.isEmpty else { return }
        try await store.requestAuthorization(toShare: [], read: types)
    }

    func observe(_ identifiers: [String], onChange: @escaping @Sendable () async -> Void) {
        let queries = identifiers.map { identifier in
            HKObserverQuery(sampleType: Self.quantityType(identifier), predicate: nil) { _, completion, error in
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
        }
        let old = observers.withLock { running in
            defer { running = queries }
            return running
        }
        old.forEach(store.stop)
        queries.forEach(store.execute)
    }

    func setBackgroundDelivery(_ on: Bool, for identifier: String) async -> Bool {
        let type = Self.quantityType(identifier)
        do {
            if on {
                try await store.enableBackgroundDelivery(for: type, frequency: .hourly)
            } else {
                try await store.disableBackgroundDelivery(for: type)
            }
            return true
        } catch {
            Log.health.error("Background delivery not changed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func readMeasurements(_ kind: HealthMeasurementKind, since anchor: Data?) async throws -> MeasurementRead {
        let start = anchor.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let descriptor = HKAnchoredObjectQueryDescriptor(
            predicates: [.quantitySample(type: Self.quantityType(kind.healthKitIdentifier))], anchor: start
        )
        let result = try await descriptor.result(for: store)
        let unit = Self.unit(kind.storedUnit)
        return MeasurementRead(
            samples: result.addedSamples.map { sample in
                HealthSampleUpload(
                    id: sample.uuid.uuidString, type: kind.rawValue, value: sample.quantity.doubleValue(for: unit),
                    unit: kind.storedUnit, date: sample.startDate, sourceName: sample.sourceRevision.source.name
                )
            },
            deleted: result.deletedObjects.map(\.uuid.uuidString),
            anchor: try? NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
        )
    }

    /// Each day's totals from `first` through `last`, as Health counts them (overlaps between phone and
    /// watch removed), plus running steps if asked: the steps inside each day's running workouts.
    func dailyTotals(_ kinds: Set<DailyTotalKind>, from first: DayKey, through last: DayKey) async throws -> [DailyTotalUpload] {
        let calendar = Calendar.current
        guard let start = first.date(calendar: calendar),
              let afterLast = last.adding(days: 1).date(calendar: calendar) else { return [] }
        let end = min(afterLast, .now)
        guard start < end else { return [] }
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        var totals: [DailyTotalUpload] = []
        var daysWithSteps: Set<DayKey> = []
        for (kind, type) in Self.dailyTypes(kinds) {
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
        guard kinds.contains(.runningSteps) else { return totals }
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

    /// The oldest day any of the kinds has a sample on, in the phone's time zone.
    func earliestDay(of kinds: Set<DailyTotalKind>) async throws -> DayKey? {
        var earliest: Date?
        for (_, type) in Self.dailyTypes(kinds) {
            let oldest = try await HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type)], sortDescriptors: [SortDescriptor(\.startDate, order: .forward)], limit: 1
            ).result(for: store).first
            if let date = oldest?.startDate, date < earliest ?? .distantFuture { earliest = date }
        }
        return earliest.map { DayKey(date: $0) }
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
}

/// HealthKit's observer completion handler isn't `Sendable`, but HealthKit allows calling it
/// from any thread once the work is done.
private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
