import Foundation

/// What Apple Health sends, a switch each in Settings › Apple Health, with a switch per kind
/// under it (``HealthSyncKind``).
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

    public var kinds: [HealthSyncKind] { HealthSyncKind.allCases.filter { $0.group == self } }

    /// The HealthKit types its kinds read, by identifier.
    public var healthKitIdentifiers: [String] { HealthSyncKind.identifiers(of: kinds) }
}

/// One kind of Health data the app sends, with its own switch (0.30.0): a body measurement, or
/// a daily total.
public enum HealthSyncKind: Hashable, Sendable, Identifiable, CaseIterable {
    case measurement(HealthMeasurementKind)
    case daily(DailyTotalKind)

    public static var allCases: [HealthSyncKind] {
        HealthMeasurementKind.allCases.map(Self.measurement) + DailyTotalKind.allCases.map(Self.daily)
    }

    /// The server's name for it (`weight`, `steps`), which is also how its switch is saved.
    public var rawValue: String {
        switch self {
        case let .measurement(kind): kind.rawValue
        case let .daily(kind): kind.rawValue
        }
    }

    public init?(rawValue: String) {
        guard let kind = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = kind
    }

    public var id: String { rawValue }

    public var group: HealthSyncGroup {
        switch self {
        case .measurement: .measurements
        case .daily: .dailyTotals
        }
    }

    public var label: String {
        switch self {
        case let .measurement(kind): kind.label
        case let .daily(kind): kind.label
        }
    }

    /// Running steps are counted from the steps inside running workouts, so they're sent only
    /// with steps.
    public static let runningSteps = HealthSyncKind.daily(.runningSteps)
    public static let steps = HealthSyncKind.daily(.steps)

    /// The HealthKit quantity types it reads, by identifier: none of its own for running steps,
    /// which read steps and workouts.
    public var healthKitIdentifiers: [String] {
        switch self {
        case let .measurement(kind): [kind.healthKitIdentifier]
        case let .daily(kind): kind.healthKitIdentifier.map { [$0] } ?? []
        }
    }

    /// Whether it reads workouts (running steps do, for the runs' steps).
    public var readsWorkouts: Bool { self == Self.runningSteps }

    /// The kinds' HealthKit types, each once, in order.
    public static func identifiers(of kinds: [HealthSyncKind]) -> [String] {
        var seen: Set<String> = []
        return kinds.flatMap(\.healthKitIdentifiers).filter { seen.insert($0).inserted }
    }
}

/// The user's choices for syncing with Apple Health, kept on the phone: on or off as a whole,
/// each group and each kind on its own, and when uploads happen. Off, a kind isn't read or sent,
/// nor watched for, nor asked permission for when Health is connected; its anchors stay, so
/// turning it back on carries on where it stopped, nothing sent twice or missed. Separate from
/// the `healthSync` feature switch, which says whether the feature is there at all.
public struct HealthSyncChoices: Equatable, Sendable {
    /// "Sync with Apple Health".
    public var isOn: Bool
    /// The groups switched off (kept rather than those on, so a group added later starts on).
    public var groupsOff: Set<HealthSyncGroup>
    /// The kinds switched off, likewise.
    public var kindsOff: Set<HealthSyncKind>
    /// "Upload automatically": new Health data is sent on its own whenever the app runs. Off,
    /// only "Send now", pulling to refresh on Health, and a backfill send anything.
    public var uploadsAutomatically: Bool
    /// "Upload in the background", under the automatic switch: whether HealthKit may wake the
    /// app to send. Off, uploads still happen while the app runs.
    public var uploadsInBackground: Bool

    static let onKey = "health.sync.on"
    static let groupsOffKey = "health.sync.groupsOff"
    static let kindsOffKey = "health.sync.kindsOff"
    static let automaticKey = "health.sync.automatic"
    static let backgroundKey = "health.sync.background"

    public init(
        isOn: Bool = true, groupsOff: Set<HealthSyncGroup> = [], kindsOff: Set<HealthSyncKind> = [],
        uploadsAutomatically: Bool = true, uploadsInBackground: Bool = true
    ) {
        self.isOn = isOn
        self.groupsOff = groupsOff
        self.kindsOff = kindsOff
        self.uploadsAutomatically = uploadsAutomatically
        self.uploadsInBackground = uploadsInBackground
    }

    /// Whether the group's switch is on, whatever the overall one says.
    public func isSwitchedOn(_ group: HealthSyncGroup) -> Bool { !groupsOff.contains(group) }

    /// Whether the kind's own switch is on, whatever its group's says.
    public func isSwitchedOn(_ kind: HealthSyncKind) -> Bool { !kindsOff.contains(kind) }

    /// Whether running steps' switch can be used: they're sent only with steps.
    public var mayChooseRunningSteps: Bool { isSwitchedOn(HealthSyncKind.steps) }

    /// Whether the group is read and sent: its own switch and the overall one on, and a kind in it.
    public func sends(_ group: HealthSyncGroup) -> Bool { group.kinds.contains(where: sends) }

    /// Whether the kind is read and sent: its switch, its group's and the overall one on (and
    /// for running steps, steps').
    public func sends(_ kind: HealthSyncKind) -> Bool {
        guard isOn, isSwitchedOn(kind.group), isSwitchedOn(kind) else { return false }
        return kind != HealthSyncKind.runningSteps || isSwitchedOn(HealthSyncKind.steps)
    }

    /// The groups read and sent.
    public var sending: [HealthSyncGroup] { HealthSyncGroup.allCases.filter(sends) }

    /// The kinds read and sent.
    public var sendingKinds: [HealthSyncKind] { HealthSyncKind.allCases.filter(sends) }

    /// Whether anything is: else there's nothing to watch for, nor to send now.
    public var sendsAnything: Bool { !sendingKinds.isEmpty }

    /// Whether new data is sent on its own, so watched for while the app runs.
    public var watches: Bool { sendsAnything && uploadsAutomatically }

    /// Whether HealthKit may wake the app to send: only under the automatic switch.
    public var wakesApp: Bool { watches && uploadsInBackground }

    public mutating func set(_ group: HealthSyncGroup, on: Bool) {
        if on { groupsOff.remove(group) } else { groupsOff.insert(group) }
    }

    public mutating func set(_ kind: HealthSyncKind, on: Bool) {
        if on { kindsOff.remove(kind) } else { kindsOff.insert(kind) }
    }

    public static func saved(in defaults: UserDefaults = .standard) -> HealthSyncChoices {
        let groupsOff = (defaults.stringArray(forKey: groupsOffKey) ?? []).compactMap(HealthSyncGroup.init(rawValue:))
        let kindsOff = (defaults.stringArray(forKey: kindsOffKey) ?? []).compactMap(HealthSyncKind.init(rawValue:))
        return HealthSyncChoices(
            isOn: defaults.object(forKey: onKey) as? Bool ?? true, groupsOff: Set(groupsOff), kindsOff: Set(kindsOff),
            uploadsAutomatically: defaults.object(forKey: automaticKey) as? Bool ?? true,
            uploadsInBackground: defaults.object(forKey: backgroundKey) as? Bool ?? true
        )
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(isOn, forKey: Self.onKey)
        defaults.set(groupsOff.map(\.rawValue).sorted(), forKey: Self.groupsOffKey)
        defaults.set(kindsOff.map(\.rawValue).sorted(), forKey: Self.kindsOffKey)
        defaults.set(uploadsAutomatically, forKey: Self.automaticKey)
        defaults.set(uploadsInBackground, forKey: Self.backgroundKey)
    }
}
