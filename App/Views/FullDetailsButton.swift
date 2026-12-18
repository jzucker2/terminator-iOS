import SwiftUI
import TerminatorKit

/// An activity's "Get its full details": a sync stores only Strava's summary, so the server
/// fetches the rest (the description, among others) on a tap (the server's 0.68.0). Shown until
/// it has them; online only, and it says what came of it.
struct FullDetailsButton: View {
    @Environment(AppModel.self) private var model
    let activity: CachedActivity

    private var state: ActivityRequestState? { model.fullDetails[activity.remoteID] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if activity.detailsFetchedAt == nil {
                Button {
                    Task { await model.getFullDetails(activity.remoteID) }
                } label: {
                    Label("Get its full details from Strava", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                .disabled(state?.sending == true)
                .accessibilityIdentifier("activity.fullDetails")
            }
            if let message = state?.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("activity.fullDetails.message")
            }
        }
    }
}
