import Foundation

/// What Apple Health sends, a switch each in Settings › Apple Health.
public enum HealthSyncGroup: String, CaseIterable, Sendable, Identifiable {
    /// Weight, waist, body fat and the rest (``HealthMeasurementKind``).
    case measurements
    /// Steps, distance, flights and active energy (``DailyTotalKind``), with running steps from
    /// running workouts.
    case dailyTotals = "daily_totals"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .measurements: "Body measurements"
        case .dailyTotals: "Daily totals"
        }
    }

    public var detail: String {
        switch self {
        case .measurements: HealthMeasurementKind.allCases.map(\.label).joined(separator: ", ")
        case .dailyTotals: "Steps, distance, flights climbed and active energy"
        }
    }

    /// The HealthKit types it reads, by identifier. Daily totals read running workouts too,
    /// for the steps run each day.
    public var healthKitIdentifiers: [String] {
        switch self {
        case .measurements: HealthMeasurementKind.allCases.map(\.healthKitIdentifier)
        case .dailyTotals: DailyTotalKind.allCases.compactMap(\.healthKitIdentifier)
        }
    }

    public var readsWorkouts: Bool { self == .dailyTotals }
}

/// The user's choices for syncing with Apple Health, kept on the phone: on or off as a whole,
/// and each group on its own. Off, a group isn't read or sent, nor watched for, nor asked
/// permission for when Health is connected; its anchors stay, so turning it back on carries on
/// where it stopped, nothing sent twice or missed. Separate from the `healthSync` feature switch,
/// which says whether the feature is there at all.
public struct HealthSyncChoices: Equatable, Sendable {
    /// "Sync with Apple Health".
    public var isOn: Bool
    /// The groups switched off (kept rather than those on, so a group added later starts on).
    public var groupsOff: Set<HealthSyncGroup>

    static let onKey = "health.sync.on"
    static let groupsOffKey = "health.sync.groupsOff"

    public init(isOn: Bool = true, groupsOff: Set<HealthSyncGroup> = []) {
        self.isOn = isOn
        self.groupsOff = groupsOff
    }

    /// Whether the group's switch is on, whatever the overall one says.
    public func isSwitchedOn(_ group: HealthSyncGroup) -> Bool { !groupsOff.contains(group) }

    /// Whether it's read and sent: its own switch and the overall one on.
    public func sends(_ group: HealthSyncGroup) -> Bool { isOn && isSwitchedOn(group) }

    /// The groups read and sent.
    public var sending: [HealthSyncGroup] { HealthSyncGroup.allCases.filter(sends) }

    /// Whether anything is: else there's nothing to watch for, nor to send now.
    public var sendsAnything: Bool { !sending.isEmpty }

    public mutating func set(_ group: HealthSyncGroup, on: Bool) {
        if on { groupsOff.remove(group) } else { groupsOff.insert(group) }
    }

    public static func saved(in defaults: UserDefaults = .standard) -> HealthSyncChoices {
        let off = (defaults.stringArray(forKey: groupsOffKey) ?? []).compactMap(HealthSyncGroup.init(rawValue:))
        return HealthSyncChoices(isOn: defaults.object(forKey: onKey) as? Bool ?? true, groupsOff: Set(off))
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(isOn, forKey: Self.onKey)
        defaults.set(groupsOff.map(\.rawValue).sorted(), forKey: Self.groupsOffKey)
    }
}
