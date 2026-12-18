import SwiftData
import SwiftUI
import TerminatorKit

/// Settings › Preferences: units, the week's first day, the time zone and the daily step goal, as the cache has
/// them, and a way to the name presets. A change shows at once and waits in the outbox (0.22.0),
/// so it works offline; a refusal puts the server's back and says so in the sync banner.
struct PreferencesSection: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Binding var message: String?
    /// The step goal being chosen, until it's saved; nil: the saved one.
    @State private var goalDraft: Int?

    static let goalStep = 500

    private var profile: CachedProfile? { profiles.first }
    private var savedGoal: Int { profile?.dailyStepGoal ?? 0 }
    private var goal: Int { goalDraft ?? savedGoal }

    var body: some View {
        Section {
            Picker("Units", selection: Binding(
                get: { profile?.units ?? "metric" },
                set: { save(PreferencesUpdate(units: $0)) }
            )) {
                Text("Metric").tag("metric")
                Text("Imperial").tag("imperial")
            }
            .accessibilityIdentifier("settings.units")
            Picker("Weeks start on", selection: Binding(
                get: { profile?.weekStart ?? "monday" },
                set: { save(PreferencesUpdate(weekStart: $0)) }
            )) {
                Text("Monday").tag("monday")
                Text("Sunday").tag("sunday")
            }
            .accessibilityIdentifier("settings.weekStart")
            Picker("Time zone", selection: Binding(
                get: { profile?.timeZone ?? "" },
                set: { save(.timeZone($0.isEmpty ? nil : $0)) }
            )) {
                ForEach(TimeZoneChoice.options(account: profile?.timeZone ?? ""), id: \.self) { zone in
                    Text(TimeZoneChoice.name(zone)).tag(zone)
                }
            }
            .accessibilityIdentifier("settings.timeZone")
            Stepper {
                LabeledContent("Daily step goal", value: goal == 0 ? "None" : goal.formatted())
            } onIncrement: {
                setGoal(Self.goalStepped(goal, up: true))
            } onDecrement: {
                setGoal(Self.goalStepped(goal, up: false))
            }
            .accessibilityIdentifier("settings.stepGoal")
            if let goalDraft {
                Button(goalDraft == 0 ? "Remove the step goal" : "Save step goal") {
                    // The draft goes once the cache shows the change, so the old goal never flashes.
                    save(PreferencesUpdate(dailyStepGoal: goalDraft)) { self.goalDraft = nil }
                }
                .accessibilityIdentifier("settings.stepGoal.save")
            }
            NotSentYetLabel(.general)
            NavigationLink("Name presets") { NamePresetsView() }
                .accessibilityIdentifier("settings.namePresets")
        } header: {
            Text("Preferences")
        } footer: {
            Text("Units are how distances show; the week's first day starts its totals; the time zone is your "
                + "account's, for Totals, injuries' days and the check-in reminder (Home follows this phone); "
                + "the step goal is drawn on Home's steps. A change made offline is sent when the network's back.")
        }
        .disabled(profile == nil)
    }

    /// The next goal up or down: a multiple of `goalStep`, so a goal set elsewhere (10,300)
    /// steps to 10,000 or 10,500 and 0 (no goal) is always reachable. Within 0 and the most.
    static func goalStepped(_ goal: Int, up: Bool) -> Int {
        let below = goal / goalStep * goalStep
        let next = up ? below + goalStep : (below == goal ? goal - goalStep : below)
        return min(max(next, 0), UserDTO.stepGoalMax)
    }

    private func setGoal(_ value: Int) {
        goalDraft = value == savedGoal ? nil : value
    }

    /// Shown at once from the cache and queued; `done` once it's there (or failed to queue).
    private func save(_ update: PreferencesUpdate, done: @escaping () -> Void = {}) {
        Task {
            defer { done() }
            do { try await model.setPreferences(update) } catch {
                message = error.localizedDescription
            }
        }
    }
}

/// Shown under a section of Settings while a change to one of its preferences waits in the outbox,
/// as gear's settings do; nothing otherwise. Read from the outbox itself, so it shows before the
/// first pull too.
struct NotSentYetLabel: View {
    @Query(filter: #Predicate<PendingOperation> { $0.entityKey.starts(with: "preferences:") })
    private var queued: [PendingOperation]
    let group: PreferenceGroup

    init(_ group: PreferenceGroup) {
        self.group = group
    }

    var body: some View {
        if group.waits(amongKeys: queued.map(\.entityKey)) {
            Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.notSentYet")
        }
    }
}
