import Foundation
import SwiftData

// The widget's snapshot, worked out from the cache as Home works out its Today and week: so the
// two show the same, changes still queued included.
extension SyncStore {
    /// Today's steps and this week's activities, as Home shows them at `now`; nil without a
    /// profile (logged out, or before the first pull).
    public func widgetSnapshot(now: Date = .now, calendar: Calendar = .current) throws -> WidgetSnapshot? {
        guard let profile = try modelContext.fetch(FetchDescriptor<CachedProfile>()).first else { return nil }
        let week = HomeSummary.week(containing: now, firstWeekday: profile.firstWeekday, calendar: calendar)
        let deleted = SyncState.pendingDelete.rawValue
        let start = week.start
        let end = week.end
        let distantPast = Date.distantPast
        let activities = try modelContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate {
            $0.syncStateRaw != deleted && ($0.startDate ?? distantPast) >= start && ($0.startDate ?? distantPast) < end
        }))
        let today = DayKey(date: now, calendar: calendar).rawValue
        let day = try modelContext.fetch(FetchDescriptor<CachedDay>(predicate: #Predicate {
            $0.dayKey == today && $0.syncStateRaw != deleted
        })).first
        // Every sport done, for the widget's choice: only the sport types, not whole activities.
        var everySport = FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.syncStateRaw != deleted })
        everySport.propertiesToFetch = [\.sportType]
        let sportsDone = try modelContext.fetch(everySport).map(\.sportType)
        return WidgetSnapshot(
            madeAt: now, steps: day?.steps, stepGoal: profile.dailyStepGoal, units: profile.unitSystem, week: week,
            activities: activities.map(\.amounts), sportsDone: sportsDone, calendar: calendar
        )
    }
}
