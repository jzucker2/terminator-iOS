import SwiftData
import SwiftUI
import TerminatorKit

/// You, your injuries and your gear, all from the cache (so offline too), with Settings in the
/// toolbar. The workout rotation joins them later.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Query(filter: CachedInjury.visible) private var injuries: [CachedInjury]
    @Query(filter: CachedCheckIn.allVisible) private var checkIns: [CachedCheckIn]
    @Query private var gear: [CachedGear]
    @Query private var pending: [PendingOperation]
    @State private var addingInjury = false

    private var profile: CachedProfile? { profiles.first }
    private var units: UnitSystem { profile?.unitSystem ?? .metric }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                youSection
                injuriesSection
                gearSection
            }
            .accessibilityIdentifier("profile.list")
            .navigationTitle("Profile")
            .toolbar {
                Button("Settings", systemImage: "gearshape") { model.showsSettings = true }
                    .accessibilityIdentifier("profile.settings")
            }
            .navigationDestination(isPresented: $model.showsSettings) { SettingsView() }
            .refreshable { await model.refresh() }
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pendingCount: pending.count) }
            .sheet(isPresented: $addingInjury) { InjuryFormSheet(injury: nil) }
        }
        .id(model.profileStackID)
    }

    private var youSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(profile?.fullName ?? profile?.email ?? "…")
                    .font(.title2.bold())
                if profile?.fullName != nil, let email = profile?.email {
                    Text(email).foregroundStyle(.secondary)
                }
            }
            if let goal = profile?.dailyStepGoal, goal > 0 {
                LabeledContent("Daily step goal", value: "\(goal.formatted()) steps")
            }
        }
    }

    private var injuriesSection: some View {
        let current = injuries.filter(\.isCurrent).sorted { $0.startedOn > $1.startedOn }
        let past = injuries.count - current.count
        return Section("Injuries") {
            ForEach(current) { injury in
                NavigationLink {
                    InjuryDetailView(injury: injury)
                } label: {
                    InjuryRow(injury: injury, checkIns: checkIns.filter { $0.injuryLocalID == injury.localID })
                }
                .accessibilityIdentifier("profile.injury")
            }
            if current.isEmpty {
                Text("No current injuries.").foregroundStyle(.secondary)
            }
            Button("Add an injury", systemImage: "plus") { addingInjury = true }
                .accessibilityIdentifier("profile.addInjury")
            if past > 0 {
                NavigationLink("Past injuries (\(past))") { PastInjuriesView() }
            }
        }
    }

    private var gearSection: some View {
        Section {
            NavigationLink {
                GearListView(units: units)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Gear")
                            NotSentIcon(state: gear.contains { $0.syncState != .synced } ? .pendingUpdate : .synced)
                        }
                        Text(gearSummary).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(ServerIcon.forGear(kind: "shoe")).resizable().scaledToFit().foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("profile.gear")
        }
    }

    /// "4 in use · Daily trainers": how many, and the default shoes.
    private var gearSummary: String {
        guard !gear.isEmpty else { return "Your shoes and bikes, after a sync" }
        let inUse = gear.filter(\.active).count
        let shoes = gear.first { $0.kind == "shoe" && $0.isDefault }
        return (["\(inUse) in use"] + [shoes?.displayName].compactMap(\.self)).joined(separator: " · ")
    }
}

/// Shoes first, then bikes, then the rest; each kind's default first, then the most recently used.
enum GearOrder {
    static func sorted(_ gear: [CachedGear]) -> [CachedGear] {
        let rank = ["shoe": 0, "bike": 1]
        return gear.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return rank[lhs.kind, default: 2] < rank[rhs.kind, default: 2] }
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return (lhs.lastUsedAt ?? .distantPast) > (rhs.lastUsedAt ?? .distantPast)
        }
    }
}

/// Check-ins in the server's order: by day, then by when they were made.
enum CheckInOrder {
    static func isOlder(_ lhs: CachedCheckIn, _ rhs: CachedCheckIn) -> Bool {
        (lhs.checkedOn, lhs.createdAt) < (rhs.checkedOn, rhs.createdAt)
    }
}
