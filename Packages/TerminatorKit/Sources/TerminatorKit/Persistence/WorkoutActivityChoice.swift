import Foundation
import SwiftData

/// An activity a workout can be attached to, as its form offers it.
public struct WorkoutActivityChoice: Identifiable, Equatable, Sendable {
    public var id: UUID
    /// nil: it isn't on this phone.
    public var name: String?
    public var start: Date?

    /// Those of `day` that have no workout, earliest first, after any of `kept` that aren't among
    /// them (the one it's attached to, whatever its day). `timeZone`: the account's, or the server's.
    public static func offered(
        on day: DayKey, timeZone: String?, keeping kept: [UUID], in context: ModelContext
    ) throws -> [WorkoutActivityChoice] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        guard let start = day.date(calendar: calendar), let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let deleted = SyncState.pendingDelete.rawValue
        let distantPast = Date.distantPast
        let ofDay = try context.fetch(FetchDescriptor<CachedActivity>(
            predicate: #Predicate {
                $0.syncStateRaw != deleted && ($0.startDate ?? distantPast) >= start && ($0.startDate ?? distantPast) < end
            },
            sortBy: [SortDescriptor(\.startDate)]
        ))
        let offered = try ofDay.filter { activity in
            if kept.contains(activity.remoteID) { return true }
            return try context.fetchCount(CachedWorkout.of(activity: activity.remoteID)) == 0
        }
        var others: [WorkoutActivityChoice] = []
        for id in kept where !ofDay.contains(where: { $0.remoteID == id }) && !others.contains(where: { $0.id == id }) {
            let activity = try context.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == id })).first
            others.append(WorkoutActivityChoice(id: id, name: activity?.displayName, start: activity?.startDate))
        }
        return others + offered.map { WorkoutActivityChoice(id: $0.remoteID, name: $0.displayName, start: $0.startDate) }
    }
}
