import Foundation

/// What the user is aiming for with a kind of measurement (the server's 0.71.0
/// `MeasurementGoal`, kept in `GET /users/me`'s `measurement_goals`): a change since the one
/// before reads as toward it or away from it.
public enum MeasurementGoal: String, CaseIterable, Sendable, Codable, Identifiable {
    /// Down is toward it.
    case lose
    /// Up is toward it.
    case gain
    /// A change no bigger than the kind's `keep_within`, either way, is toward it.
    case keep

    public var id: String { rawValue }

    /// Settings' words for it, as the server's web app has them.
    public var label: String {
        switch self {
        case .lose: "Lose"
        case .gain: "Gain"
        case .keep: "Keep"
        }
    }

    /// The goals in `measurement_goals`, by kind: a kind or goal this app doesn't know is left out.
    public static func byKind(_ goals: [String: String]) -> [HealthMeasurementKind: MeasurementGoal] {
        var known: [HealthMeasurementKind: MeasurementGoal] = [:]
        for (kind, goal) in goals {
            if let kind = HealthMeasurementKind(rawValue: kind), let goal = MeasurementGoal(rawValue: goal) {
                known[kind] = goal
            }
        }
        return known
    }
}

/// Each kind's `keep_within` from `GET /apple-health/kinds` (the server's 0.71.0): how big a
/// change counts as kept, in the stored unit. Remembered on the phone, so a `keep` goal is judged
/// offline once the server has answered once; until then a `keep` change isn't coloured.
public struct MeasurementKeepLimits: Sendable, Equatable {
    public private(set) var byKind: [HealthMeasurementKind: Double]

    static let defaultsKey = "measurements.keepWithin"

    public init(_ byKind: [HealthMeasurementKind: Double] = [:]) {
        self.byKind = byKind
    }

    /// From the server's kinds: a kind this app doesn't know is left out.
    public init(kinds: [MeasurementKindDTO]) {
        var limits: [HealthMeasurementKind: Double] = [:]
        for kind in kinds {
            if let known = HealthMeasurementKind(rawValue: kind.kind) { limits[known] = kind.keepWithin }
        }
        byKind = limits
    }

    public subscript(kind: HealthMeasurementKind) -> Double? { byKind[kind] }

    public static func saved(in defaults: UserDefaults = .standard) -> MeasurementKeepLimits {
        let stored = defaults.dictionary(forKey: defaultsKey) as? [String: Double] ?? [:]
        var limits: [HealthMeasurementKind: Double] = [:]
        for (kind, limit) in stored {
            if let known = HealthMeasurementKind(rawValue: kind) { limits[known] = limit }
        }
        return MeasurementKeepLimits(limits)
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(Dictionary(uniqueKeysWithValues: byKind.map { ($0.key.rawValue, $0.value) }), forKey: Self.defaultsKey)
    }

    /// Forgotten on log out: the next server may say otherwise.
    public static func forget(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
