import Foundation

/// The user's units preference (`units` on the server). Only for display: the API always
/// speaks SI.
public enum UnitSystem: String, Sendable, CaseIterable {
    case metric, imperial
}

/// The body measurements the server keeps, with their HealthKit types and units. Mirrors
/// `MeasurementKind` in the backend's `app/models/apple_health.py`.
public enum HealthMeasurementKind: String, CaseIterable, Sendable, Codable, Identifiable {
    case weight
    case waist
    case bodyFat = "body_fat"
    case leanBodyMass = "lean_body_mass"
    case bmi
    case height

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .weight: "Weight"
        case .waist: "Waist"
        case .bodyFat: "Body fat"
        case .leanBodyMass: "Lean body mass"
        case .bmi: "BMI"
        case .height: "Height"
        }
    }

    public var healthKitIdentifier: String {
        switch self {
        case .weight: "HKQuantityTypeIdentifierBodyMass"
        case .waist: "HKQuantityTypeIdentifierWaistCircumference"
        case .bodyFat: "HKQuantityTypeIdentifierBodyFatPercentage"
        case .leanBodyMass: "HKQuantityTypeIdentifierLeanBodyMass"
        case .bmi: "HKQuantityTypeIdentifierBodyMassIndex"
        case .height: "HKQuantityTypeIdentifierHeight"
        }
    }

    public static func forHealthKit(_ identifier: String) -> HealthMeasurementKind? {
        allCases.first { $0.healthKitIdentifier == identifier }
    }

    /// The unit the server stores and returns it in. HealthKit uploads are sent in this too.
    public var storedUnit: String {
        switch self {
        case .weight, .leanBodyMass: "kg"
        case .waist, .height: "m"
        case .bodyFat: "fraction"
        case .bmi: "count"
        }
    }

    /// The sensible range, in the stored unit: the server refuses anything outside it, which
    /// catches a number typed in the wrong unit. The server's `KINDS` (its `low` and `high`),
    /// checked in `MeasurementEntryTests`.
    public var storedRange: ClosedRange<Double> {
        switch self {
        case .weight: 1...650
        case .waist: 0.2...3
        case .bodyFat: 0.01...0.8
        case .leanBodyMass: 1...400
        case .bmi: 5...150
        case .height: 0.3...2.8
        }
    }

    /// The sensible range in `unit`, to a tenth and never outside the real one, so that either end,
    /// typed as it's shown, is taken: 1 kg is 2.2046 lb, and 2.2 would be refused.
    public func enterableRange(in unit: String) -> ClosedRange<Double> {
        func tenth(_ bound: Double, inward step: Double) -> Double {
            let tenths = (fromStoredUnit(value: bound, to: unit) * 10).rounded()
            let taken = storedRange.contains(toStoredUnit(value: tenths / 10, from: unit))
            return (taken ? tenths : tenths + step) / 10
        }
        return tenth(storedRange.lowerBound, inward: 1)...tenth(storedRange.upperBound, inward: -1)
    }

    /// The unit to type it in (and to show it in), for a unit system.
    public func entryUnit(for system: UnitSystem) -> String {
        switch (self, system) {
        case (.weight, .metric), (.leanBodyMass, .metric): "kg"
        case (.weight, .imperial), (.leanBodyMass, .imperial): "lb"
        case (.waist, .metric), (.height, .metric): "cm"
        case (.waist, .imperial), (.height, .imperial): "in"
        case (.bodyFat, _): "%"
        case (.bmi, _): "count"
        }
    }

    /// Converts between this kind's stored unit and the units the server accepts for it.
    private static let factors: [String: Double] = [
        "kg": 1, "g": 0.001, "lb": 0.45359237, "st": 6.35029318,
        "m": 1, "cm": 0.01, "mm": 0.001, "in": 0.0254, "ft": 0.3048,
        "fraction": 1, "%": 0.01, "count": 1
    ]

    public func toStoredUnit(value: Double, from unit: String) -> Double {
        value * (Self.factors[unit] ?? 1)
    }

    public func fromStoredUnit(value: Double, to unit: String) -> Double {
        value / (Self.factors[unit] ?? 1)
    }

    /// "81.5 kg", "32.1 in", "18.2 %": a stored value, shown in the user's units.
    public func formatted(storedValue: Double, system: UnitSystem) -> String {
        let unit = entryUnit(for: system)
        let value = fromStoredUnit(value: storedValue, to: unit)
        let number = value.formatted(.number.precision(.fractionLength(0...1)))
        return unit == "count" ? number : "\(number) \(unit)"
    }
}

/// The daily totals the server keeps. Mirrors `DailyKind` on the server.
public enum DailyTotalKind: String, CaseIterable, Sendable {
    case steps
    case runningSteps = "running_steps"
    case walkingRunningDistance = "walking_running_distance"
    case flightsClimbed = "flights_climbed"
    case activeEnergy = "active_energy"

    public var label: String {
        switch self {
        case .steps: "Steps"
        case .runningSteps: "Running steps"
        case .walkingRunningDistance: "Walking and running distance"
        case .flightsClimbed: "Flights climbed"
        case .activeEnergy: "Active energy"
        }
    }

    /// `nil` for running steps, which the phone works out from its running workouts.
    public var healthKitIdentifier: String? {
        switch self {
        case .steps: "HKQuantityTypeIdentifierStepCount"
        case .runningSteps: nil
        case .walkingRunningDistance: "HKQuantityTypeIdentifierDistanceWalkingRunning"
        case .flightsClimbed: "HKQuantityTypeIdentifierFlightsClimbed"
        case .activeEnergy: "HKQuantityTypeIdentifierActiveEnergyBurned"
        }
    }

    /// The unit uploads are sent in.
    public var uploadUnit: String {
        switch self {
        case .steps, .runningSteps, .flightsClimbed: "count"
        case .walkingRunningDistance: "m"
        case .activeEnergy: "kcal"
        }
    }
}

/// Splits a Health upload so none is over the server's limit (1000 samples, 1000 deletions and
/// 1000 daily totals an upload).
public enum HealthUploadBatcher {
    public static let maxPerUpload = 1000

    public static func batches(_ upload: HealthUpload, max: Int = maxPerUpload) -> [HealthUpload] {
        guard !upload.isEmpty else { return [] }
        let samples = upload.samples.chunked(max)
        let deleted = upload.deleted.chunked(max)
        let daily = upload.daily.chunked(max)
        let count = Swift.max(samples.count, deleted.count, daily.count)
        // Deletions go first, as the server applies them before storing samples.
        return (0..<count).map { index in
            HealthUpload(
                samples: index < samples.count ? samples[index] : [],
                deleted: index < deleted.count ? deleted[index] : [],
                daily: index < daily.count ? daily[index] : []
            )
        }
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
