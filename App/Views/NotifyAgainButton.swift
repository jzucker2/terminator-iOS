import SwiftUI
import TerminatorKit

/// An activity's page: has the server send its notifications again, for one missed, dismissed,
/// or from before the app was set up. Shown for runs, workouts and yoga, the sports that get
/// notifications. Needs the network; the server's refusal is shown as it words it.
struct NotifyAgainButton: View {
    @Environment(AppModel.self) private var model
    let activityID: UUID
    @State private var sending = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await send() }
            } label: {
                Label("Send its notifications again", systemImage: "bell.badge")
            }
            .buttonStyle(.bordered)
            .disabled(sending)
            .accessibilityIdentifier("activity.notifyAgain")
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("activity.notifyAgain.message")
            }
        }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            let job = try await model.notifyAgain(activityID)
            message = job.alreadyQueued
                ? "They're already on their way."
                : "Sent to your phones: they should arrive in a moment."
        } catch {
            message = error.localizedDescription
        }
    }
}
