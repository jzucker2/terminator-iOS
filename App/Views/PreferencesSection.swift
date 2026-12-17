import SwiftData
import SwiftUI
import TerminatorKit

/// Settings › Preferences: units, the week's first day and the daily step goal, as the cache has
/// them, and a way to the name presets. Changing one needs the network (it's sent at once, not
/// queued); a refusal puts it back and says why.
struct PreferencesSection: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Binding var message: String?
    /// What a change being saved shows until the cache has the server's answer.
    @State private var shownUnits: String?
    @State private var shownWeekStart: String?
    /// The step goal being chosen, until it's saved; nil: the saved one.
    @State private var goalDraft: Int?
    @State private var saving = false

    static let goalStep = 500

    private var profile: CachedProfile? { profiles.first }
    private var savedGoal: Int { profile?.dailyStepGoal ?? 0 }
    private var goal: Int { goalDraft ?? savedGoal }

    var body: some View {
        Section {
            Picker("Units", selection: Binding(
                get: { shownUnits ?? profile?.units ?? "metric" },
                set: { units in save(PreferencesUpdate(units: units)) { shownUnits = $0 ? units : nil } }
            )) {
                Text("Metric").tag("metric")
                Text("Imperial").tag("imperial")
            }
            .accessibilityIdentifier("settings.units")
            Picker("Weeks start on", selection: Binding(
                get: { shownWeekStart ?? profile?.weekStart ?? "monday" },
                set: { start in save(PreferencesUpdate(weekStart: start)) { shownWeekStart = $0 ? start : nil } }
            )) {
                Text("Monday").tag("monday")
                Text("Sunday").tag("sunday")
            }
            .accessibilityIdentifier("settings.weekStart")
            Stepper(
                value: Binding(get: { goal }, set: { goalDraft = $0 == savedGoal ? nil : $0 }),
                in: 0...UserDTO.stepGoalMax, step: Self.goalStep
            ) {
                LabeledContent("Daily step goal", value: goal == 0 ? "None" : goal.formatted())
            }
            .accessibilityIdentifier("settings.stepGoal")
            if let goalDraft {
                Button(goalDraft == 0 ? "Remove the step goal" : "Save step goal") {
                    save(PreferencesUpdate(dailyStepGoal: goalDraft)) { sending in
                        if !sending { self.goalDraft = nil }
                    }
                }
                .accessibilityIdentifier("settings.stepGoal.save")
            }
            NavigationLink("Name presets") { NamePresetsView() }
                .accessibilityIdentifier("settings.namePresets")
        } header: {
            Text("Preferences")
        } footer: {
            Text("Units are how distances show; the week's first day starts its totals; "
                + "the step goal is drawn on Home's steps. Changing them needs the network.")
        }
        .disabled(saving || profile == nil)
    }

    /// Sends a change. `shown(true)` shows it while it's on its way, `shown(false)` once it's
    /// done (the cache then has the answer) or refused (the cache never changed).
    private func save(_ update: PreferencesUpdate, shown: @escaping (Bool) -> Void) {
        guard !saving else { return }
        saving = true
        shown(true)
        Task {
            defer {
                saving = false
                shown(false)
            }
            do {
                try await model.setPreferences(update)
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
