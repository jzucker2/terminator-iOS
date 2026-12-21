import SwiftData
import SwiftUI
import TerminatorKit

/// On a current injury's page, as the server's web app has it: workouts that would make it worse
/// can be paused in the rotation, which this opens at its pause switches. Only with a rotation.
struct PauseWorkoutsSection: View {
    @Query private var rotations: [CachedRotation]
    @State private var pausing = false

    var body: some View {
        if let rules = rotations.first?.rules, rules.isSetUp {
            Section {
                // The sheet on the button: on the section it would go to each of its views.
                Button("Pause workouts in your rotation", systemImage: "pause.circle") { pausing = true }
                    .accessibilityIdentifier("injury.pauseWorkouts")
                    .sheet(isPresented: $pausing) { RotationEditorSheet(current: rules, showsPaused: true) }
            } footer: {
                Text("Workouts that would make it worse can be left out of your rotation for now: pause them there.")
            }
        }
    }
}
