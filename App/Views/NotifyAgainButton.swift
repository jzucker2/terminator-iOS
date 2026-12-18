import SwiftUI
import TerminatorKit

/// An activity's page: has the server send its notifications again, for one missed, dismissed,
/// or from before the app was set up. Shown for runs, workouts and yoga, the sports that get
/// notifications. Needs the network; the server's refusal is shown as it words it. How it went
/// is kept on the model, by activity, so it follows the activity, not the page.
struct NotifyAgainButton: View {
    @Environment(AppModel.self) private var model
    let activityID: UUID

    private var state: ActivityRequestState? { model.notifyAgain[activityID] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await model.sendNotificationsAgain(activityID) }
            } label: {
                Label("Send its notifications again", systemImage: "bell.badge")
            }
            .buttonStyle(.bordered)
            .disabled(state?.sending == true)
            .accessibilityIdentifier("activity.notifyAgain")
            if let message = state?.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("activity.notifyAgain.message")
            }
        }
    }
}
