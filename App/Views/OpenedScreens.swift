import SwiftData
import SwiftUI
import TerminatorKit

// What a `navigationDestination` opens. SwiftUI makes that view again each time it looks at the
// stack, and draws it again unless it's equal to the last. One with a `@Query` never is: Settings
// was drawn twice as it opened, and with a filtered query without end, at 100% CPU (0.49.1).
// These hold only what they're given, so they're equal, and the queries are a view further in.
// `Equatable` keeps it so: one with a `@Query` or a `@State` doesn't compile. Two lint rules
// (`opened_screen`, `opened_screen_equatable`) see that what's opened is one of these.

struct SettingsScreen: View, Equatable {
    var body: some View { SettingsView() }
}

/// A check-in reminder's injury, by its server id.
struct InjuryScreen: View, Equatable {
    let id: UUID

    var body: some View { OpenedInjury(id: id) }
}

private struct OpenedInjury: View {
    let id: UUID
    @Query(filter: CachedInjury.visible) private var injuries: [CachedInjury]

    var body: some View {
        if let injury = injuries.first(where: { $0.remoteID == id }) {
            InjuryDetailView(injury: injury)
        } else {  // gone since
            ContentUnavailableView("Injury not found", systemImage: "bandage", description: Text("It may have been deleted."))
        }
    }
}

/// An "Open in the app" link's gear, by Strava's id.
struct GearScreen: View, Equatable {
    let id: String

    var body: some View { OpenedGear(id: id) }
}

private struct OpenedGear: View {
    let id: String
    @Query private var gear: [CachedGear]

    var body: some View {
        if let item = gear.first(where: { $0.gearID == id }) {
            GearDetailView(gear: item)
        } else {  // not cached
            ContentUnavailableView(
                "Gear not found", systemImage: "shoe", description: Text("Pull to refresh on Profile, then open the link again.")
            )
        }
    }
}

/// Records' runs whose best efforts may be missing.
struct RunsWithoutDetailsScreen: View, Equatable {
    let period: RecordsPeriod
    let units: UnitSystem

    var body: some View { RunsWithoutDetailsView(period: period, units: units) }
}
