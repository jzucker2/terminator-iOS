import SwiftData
import SwiftUI
import TerminatorKit

/// Settings › Measurement goals (the server's 0.71.0): lose, gain or keep, for each kind, which
/// colours each measurement's change on the Health tab. The cached profile's, like the other
/// preferences: it changes offline, through the outbox, a kind at a time.
struct MeasurementGoalsSection: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Binding var message: String?

    private var profile: CachedProfile? { profiles.first }

    var body: some View {
        Section {
            if let profile, profile.measurementGoalsJSON != nil {
                let goals = profile.measurementGoals
                ForEach(HealthMeasurementKind.allCases) { kind in
                    Picker(kind.label, selection: Binding(
                        get: { goals[kind] },
                        set: { change(.measurementGoal($0, for: kind)) }
                    )) {
                        Text("No goal").tag(MeasurementGoal?.none)
                        ForEach(MeasurementGoal.allCases) { goal in
                            Text(goal.label).tag(MeasurementGoal?.some(goal))
                        }
                    }
                    .accessibilityIdentifier("settings.goal.\(kind.rawValue)")
                }
                NotSentYetLabel(.measurementGoals)
            } else {
                Text("Shows after the next sync.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Measurement goals")
        } footer: {
            Text("The Health tab shows each measurement's change since the one before: green toward your goal, "
                + "red away from it. “Keep” counts a small change either way as kept, since measurements "
                + "wobble from day to day.")
        }
    }

    private func change(_ update: PreferencesUpdate) {
        Task {
            do { try await model.setPreferences(update) } catch {
                message = error.localizedDescription
            }
        }
    }
}
