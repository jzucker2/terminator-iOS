import Foundation

/// What the Edit sheet orders gear by.
public protocol EditableGear {
    var gearID: String { get }
    var running: Bool { get }
    var isDefault: Bool { get }
    var lastUsedAt: Date? { get }
}

extension CachedGear: EditableGear {}

/// The order gear is offered in when editing an activity, as the server's web app offers it
/// (its `gear.for_edit`): for a run, gear for runs first; then the defaults; each group most
/// recently used first (never used last). Nothing is hidden by sport, since the sport can
/// change in the same sheet. The Gear screen keeps its own order (`GearOrder`).
public enum EditGearOrder {
    public static func sorted<Gear: EditableGear>(_ gear: [Gear], sportType: String?) -> [Gear] {
        let run = SportType.isRun(sportType)
        return gear.sorted { lhs, rhs in
            if run, lhs.running != rhs.running { return lhs.running }
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            let left = lhs.lastUsedAt ?? .distantPast, right = rhs.lastUsedAt ?? .distantPast
            return left != right ? left > right : lhs.gearID < rhs.gearID
        }
    }
}
