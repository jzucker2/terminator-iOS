import SwiftData
import SwiftUI
import TerminatorKit

/// You, your injuries, your workout rotation and your gear, all from the cache (so offline
/// too), with Settings in the toolbar.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Query(filter: CachedInjury.visible) private var injuries: [CachedInjury]
    @Query(filter: CachedCheckIn.allVisible) private var checkIns: [CachedCheckIn]
    @Query private var gear: [CachedGear]
    @Query private var rotations: [CachedRotation]
    @Query private var pending: [PendingOperation]
    @State private var addingInjury = false
    @State private var editingRotation = false

    private var profile: CachedProfile? { profiles.first }
    private var units: UnitSystem { profile?.unitSystem ?? .metric }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                youSection
                injuriesSection
                rotationSection
                gearSection
                exercisesSection
                recordsSection
            }
            .accessibilityIdentifier("profile.list")
            .navigationTitle("Profile")
            .toolbar {
                Button("Settings", systemImage: "gearshape") { model.showsSettings = true }
                    .accessibilityIdentifier("profile.settings")
            }
            .navigationDestination(isPresented: $model.showsSettings) { SettingsView() }
            .navigationDestination(item: $model.openedInjuryID) { id in
                // A check-in reminder's injury, by its server id; gone since, if not cached.
                if let injury = injuries.first(where: { $0.remoteID == id }) {
                    InjuryDetailView(injury: injury)
                } else {
                    ContentUnavailableView("Injury not found", systemImage: "bandage", description: Text("It may have been deleted."))
                }
            }
            .navigationDestination(item: $model.openedGearID) { id in
                // An "Open in the app" link's gear, by Strava's id; not cached if it's gone.
                if let item = gear.first(where: { $0.gearID == id }) {
                    GearDetailView(gear: item)
                } else {
                    ContentUnavailableView(
                        "Gear not found", systemImage: "shoe", description: Text("Pull to refresh on Profile, then open the link again.")
                    )
                }
            }
            .refreshable { await model.refresh(everything: true) }
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pending: pending) }
            .sheet(isPresented: $addingInjury) { InjuryFormSheet(injury: nil) }
            .sheet(isPresented: $editingRotation) { RotationEditorSheet(current: rotations.first?.rules ?? .none) }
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

    /// Only with a server that has rotation rules (pulled at least once).
    @ViewBuilder private var rotationSection: some View {
        if let rotation = rotations.first {
            Section {
                Button { editingRotation = true } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Workout rotation")
                                NotSentIcon(state: rotation.syncState)
                            }
                            Text(Self.summary(of: rotation.rules)).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90").foregroundStyle(.tint)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)  // a row like Gear's, not tinted text
                .accessibilityIdentifier("profile.rotation")
            }
        }
    }

    /// "3 days · 1 paused · not on Home", or "Not set up".
    static func summary(of rules: RotationRules) -> String {
        guard rules.isSetUp else { return "Not set up" }
        var parts = [rules.days.count == 1 ? "1 day" : "\(rules.days.count) days"]
        if !rules.paused.isEmpty { parts.append("\(rules.paused.count) paused") }
        if !rules.showOnHome { parts.append("not on Home") }
        return parts.joined(separator: " · ")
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
                    ServerIconImage(ServerIcon.forGear(kind: "shoe"))
                }
            }
            .accessibilityIdentifier("profile.gear")
        }
    }

    private var exercisesSection: some View {
        Section {
            NavigationLink {
                WorkoutsView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workouts")
                        Text("What you did, with your sets").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "list.bullet.clipboard").foregroundStyle(.tint)
                }
            }
            .accessibilityIdentifier("profile.workouts")
            NavigationLink {
                RoutinesView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Routines")
                        Text("Exercises and sets to log a workout from").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "list.bullet.clipboard").foregroundStyle(.tint)
                }
            }
            .accessibilityIdentifier("profile.routines")
            NavigationLink {
                ExercisesView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Exercises")
                        Text("Exercises and yoga poses, and your own").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    ServerIconImage(ExerciseWords.icon(of: ExerciseWords.exercise))
                }
            }
            .accessibilityIdentifier("profile.exercises")
        }
    }

    /// Records, the sheet Activities opens too: Profile is where the web app keeps its link.
    private var recordsSection: some View {
        Section {
            Button { model.showsRecords = true } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Records")
                        Text("Your fastest at each distance").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "trophy").foregroundStyle(.tint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)  // a row like Gear's, not tinted text
            .accessibilityIdentifier("profile.records")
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
