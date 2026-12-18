import SwiftUI
import TerminatorKit

/// Activities' filter, in the toolbar: how far back, which sports and which gear, each a switch
/// in the menu, and a way back to everything. The sports and gear offered are the cached
/// activities' (and gear in use), so a filter never offers what nothing has.
struct ActivityFilterMenu: View {
    @Binding var filter: ActivityFilter
    let activities: [CachedActivity]
    let gear: [CachedGear]

    var body: some View {
        Menu {
            Picker("Dates", selection: $filter.dates) {
                ForEach(ActivityFilter.DateRange.allCases, id: \.self) { range in
                    Text(range.title).tag(range)
                }
            }
            .pickerStyle(.menu)
            Section("Sports") {
                let sports = Self.sports(activities)
                // "Running, every kind" first, as the server's web app has it (its 0.72.0).
                ForEach(SportGroup.offered(among: Set(sports), chosen: filter.sportTypes), id: \.name) { group in
                    Toggle("\(group.label), every kind", isOn: binding(group.name, in: \.sportTypes))
                }
                ForEach(sports, id: \.self) { sport in
                    Toggle(Self.sportName(sport), isOn: binding(sport, in: \.sportTypes))
                }
            }
            let gearChoices = Self.gear(gear, activities: activities)
            if !gearChoices.isEmpty {
                Section("Gear") {
                    ForEach(gearChoices, id: \.id) { item in
                        Toggle(item.name, isOn: binding(item.id, in: \.gearIDs))
                    }
                }
            }
            if !filter.isEmpty {
                Button("Show everything", systemImage: "line.3.horizontal.decrease.circle") { filter = ActivityFilter() }
            }
        } label: {
            Label("Filter", systemImage: filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityIdentifier("activities.filter")
    }

    private func binding(_ value: String, in path: WritableKeyPath<ActivityFilter, Set<String>>) -> Binding<Bool> {
        Binding(
            get: { filter[keyPath: path].contains(value) },
            set: { on in
                if on { filter[keyPath: path].insert(value) } else { filter[keyPath: path].remove(value) }
            }
        )
    }

    /// The cached activities' sports, by name ("unknown" for those without one).
    static func sports(_ activities: [CachedActivity]) -> [String] {
        Set(activities.map { ActivityFilter.sport($0.sportType) }).sorted { sportName($0) < sportName($1) }
    }

    static func sportName(_ sport: String) -> String {
        sport == ActivityFilter.noSport ? "No sport" : SportType.displayName(sport)
    }

    /// Gear in use or on a cached activity, by name, then "No gear" if any activity has none.
    static func gear(_ gear: [CachedGear], activities: [CachedActivity]) -> [(id: String, name: String)] {
        let used = Set(activities.compactMap(\.gearID))
        var choices = gear.filter { $0.active || used.contains($0.gearID) }
            .map { (id: $0.gearID, name: $0.displayName) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Gear an activity wears that isn't cached (not the user's any more): by its id.
        let known = Set(choices.map(\.id))
        choices += used.subtracting(known).sorted().map { (id: $0, name: $0) }
        if activities.contains(where: { $0.gearID == nil }) {
            choices.append((id: ActivityFilter.noGear, name: "No gear"))
        }
        return choices
    }
}
